import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { num } from '@/lib/erp';
import { identificacion, MATRIZ_DOCUMENTOS, TIPOS_DOC, type DocLista, type FichaDoc } from '@/lib/recorridoCompras';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import CifraViva from '../../CifraViva';
import Confirmar from '../../Confirmar';
import BotonEnviar from '../../Envio';
import CamposDoc from '../../documento/CamposDoc';
import { anularDocProveedor, corregirDocProveedor, distribuirDocProveedor } from '../../acciones';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/compras/documentos';
const TITULO = 'Documentos de proveedores';
const VISTAS = [['', 'Todos'], ['pendiente', 'Con importe sin distribuir'], ['sin_cuf', 'Factura con CUF pendiente'], ['anulado', 'Sin efecto']] as const;

/** Compras y Acopio › Documentos de proveedores (F4): cada documento una sola vez, con su importe repartido entre las obligaciones. */
export default async function PaginaDocumentos({ searchParams }: { searchParams: Promise<{ doc?: string; q?: string; ver?: string; ok?: string; error?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const una = /^[0-9a-f-]{36}$/i.test(q.doc ?? '');
  const { data, error } = una ? await supabase.rpc('erp_doc_proveedor_ver', { p_id: q.doc }) : await supabase.rpc('erp_docs_proveedor_lista');
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (error) return <><AvisoLectura /><Encabezado titulo={TITULO} /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  if (una) return <Ficha d={data as FichaDoc} ok={q.ok} error={q.error} />;
  const texto = (q.q ?? '').trim().toLowerCase();
  const todos = (data ?? []) as DocLista[];
  const filas = todos.filter((d) => (!texto || `${d.numero} ${d.tercero} ${d.cuf ?? ''} ${d.autorizacion ?? ''} ${d.obligaciones.join(' ')}`.toLowerCase().includes(texto))
    && (q.ver === 'anulado' ? !!d.anulado_en : !d.anulado_en && (q.ver === 'pendiente' ? num(d.pendiente) > 0 : q.ver === 'sin_cuf' ? d.sin_codigo === 'pendiente' : true)));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Facturas, liquidaciones, recibos y retenciones. Respaldan la deuda; no la crean.">
        <Link className="boton secundario erp-boton-link" href="/erp/compras/recorrido">Compras hasta el pago</Link>
      </Encabezado>
      <Resultado ok={q.ok} error={q.error} />
      <ComoFunciona>
        <p>El documento se registra desde la compra o el lote que respalda, una sola vez. Si cubre varias compras del mismo proveedor, aquí se distribuye su importe entre ellas.</p>
        <p>Lo que no se distribuye queda a la vista. Anular o corregir un documento no cambia la deuda ni los pagos.</p>
      </ComoFunciona>
      <form className="erp-filtros-cartera" action={RUTA} role="search" key={JSON.stringify(q)}>
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Número, CUF, proveedor o compra" aria-label="Número, CUF, proveedor o compra" />
        <label>Ver<select name="ver" defaultValue={q.ver ?? ''}>{VISTAS.map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay documentos con ese filtro.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Documento y proveedor</th><th className="num">Importe</th><th className="num">Sin distribuir</th><th>Respalda</th></tr></thead>
            <tbody>{filas.map((d) => (
              <tr key={d.id}><td>{fechaCorta(d.fecha)}</td>
                <td><Link href={`${RUTA}?doc=${d.id}`}><strong>{TIPOS_DOC[d.tipo]} {d.numero}</strong></Link> · {d.tercero}<span className="erp-secundario">{identificacion(d)}</span></td>
                <td className="num">{monto(num(d.monto), d.moneda)}</td>
                <td className="num">{d.anulado_en || num(d.pendiente) === 0 ? '—' : <strong>{monto(num(d.pendiente), d.moneda)}</strong>}</td>
                <td>{d.anulado_en ? <><Chip>Sin efecto</Chip><span className="erp-secundario">{d.motivo}</span></> : d.obligaciones.length ? d.obligaciones.join(', ') : <Chip tono="espera">Nada todavía</Chip>}</td></tr>
            ))}</tbody>
            <tfoot><tr><td colSpan={5}>{filas.length} de {todos.length} documentos</td></tr></tfoot>
          </table></div>
        )}
      </section>
      <details className="erp-tarjeta erp-detalle"><summary>Documentos por tipo de operación <Chip tono="espera">Propuesta sin validar</Chip></summary>
        <p className="ayuda">Mientras Gerencia no la valide, solo produce avisos: no impide registrar, aprobar ni pagar.</p>
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
          <thead><tr><th>Operación</th><th>Obligatorio</th><th>Alternativa</th><th>Excepción que autoriza Gerencia</th></tr></thead>
          <tbody>{MATRIZ_DOCUMENTOS.map((r) => <tr key={r.operacion}><td><strong>{r.operacion}</strong></td><td>{r.obligatorio}</td><td>{r.alternativo}</td><td>{r.excepcion}</td></tr>)}</tbody>
        </table></div>
      </details>
    </>
  );
}

function Ficha({ d, ok, error }: { d: FichaDoc; ok?: string; error?: string }) {
  const volver = `${RUTA}?doc=${d.id}`;
  const nombre = `${TIPOS_DOC[d.tipo]} ${d.numero}`;
  const m = (v: number) => monto(num(v), d.moneda);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={nombre} ayuda={<><Link href={`/erp/terceros/${d.tercero_id}`}>{d.tercero}</Link>{` · ${fechaCorta(d.fecha)}`}{identificacion(d) ? <span title={d.cuf ?? undefined}> · {identificacion(d)}</span> : null}</>}>
        <Link className="boton secundario erp-boton-link" href={RUTA}>Todos los documentos</Link>
        {d.anulado_en ? null : (
          <form action={anularDocProveedor}><input type="hidden" name="id" value={d.id} /><input type="hidden" name="volver" value={volver} />
            <Confirmar texto="Anular" peligro motivo claseBoton="boton secundario erp-texto-peligro" titulo={`Anular ${nombre.toLowerCase()}`} detalle="El documento queda a la vista, sin efecto. La deuda y los pagos no cambian." confirmar="Anular documento" /></form>
        )}
      </Encabezado>
      <Resultado ok={ok} error={error} />
      {d.anulado_en ? <p className="erp-aviso espera">Sin efecto desde el {fechaHoraBo(d.anulado_en)}{d.anulo ? `, por ${d.anulo}` : ''}. {d.anulado_motivo}.{d.corregido_en ? <> <Link href={`${RUTA}?doc=${d.corregido_en}`}>Ver el documento corregido</Link></> : null}</p> : null}
      <section className="erp-cifras" aria-label="Importe del documento">
        <div className="erp-cifra"><span>Importe del documento</span><strong>{m(d.monto)}</strong></div>
        <div className="erp-cifra"><span>Distribuido</span><strong>{m(d.asignado)}</strong></div>
        <div className="erp-cifra"><span>Sin distribuir</span><strong>{m(d.pendiente)}</strong></div>
      </section>
      {d.corrige_a ? <p className="ayuda">Corrige a <Link href={`${RUTA}?doc=${d.corrige_a}`}>un registro anterior</Link>.</p> : null}
      {d.anulado_en ? null : (
        <form action={distribuirDocProveedor} className="erp-tarjeta erp-tarjeta-tabla">
          <input type="hidden" name="id" value={d.id} /><input type="hidden" name="volver" value={volver} /><input type="hidden" name="filas" value={d.obligaciones.length} />
          <div className="erp-tarjeta-cabeza"><h2>Distribución entre las compras de {d.tercero}</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Obligación</th><th className="num">Importe</th><th className="num">Respaldado por otros</th><th className="num">Asignar de este documento</th></tr></thead>
            <tbody>{d.obligaciones.map((o, i) => (
              <tr key={o.tipo + o.id}><td><Link href={`/erp/documento?tipo=${o.tipo}&id=${o.id}`}><strong>{o.documento}</strong></Link><span className="erp-secundario">{fechaCorta(o.fecha)} · {o.detalle}</span></td>
                <td className="num">{o.importe === null || !o.moneda ? 'Sin precio' : monto(num(o.importe), o.moneda)}{o.moneda && o.deuda === null && o.importe !== null ? <span className="erp-secundario">Todavía no es deuda</span> : null}</td>
                <td className="num">{num(o.otros) > 0 ? m(num(o.otros)) : '—'}</td>
                <td className="num"><input type="hidden" name={`oblig_${i}`} value={`${o.tipo}:${o.id}`} /><input className="erp-campo-c erp-campo-barra num" name={`asig_${i}`} inputMode="decimal" size={12} aria-label={`Importe para ${o.documento}`} defaultValue={o.asignado ? num(o.asignado).toLocaleString('es-BO', { minimumFractionDigits: 2 }) : ''} /></td></tr>
            ))}</tbody>
            <tfoot><tr><td colSpan={3}>Quedará sin distribuir</td><td className="num"><strong><CifraViva modo="suma" campo="asig" filas={d.obligaciones.length} negar base={num(d.monto)} moneda={d.moneda} /></strong></td></tr></tfoot>
          </table></div>
          <div className="erp-formulario" style={{ padding: 12 }}>
            {num(d.asignado) > 0 ? <label className="erp-campo">Motivo, si cambia un importe ya asignado<input name="motivo" maxLength={300} /></label> : null}
            <div><BotonEnviar texto="Guardar distribución" className="boton" /></div>
          </div>
        </form>
      )}
      {d.anulado_en ? null : (
        <details className="erp-tarjeta erp-detalle"><summary>Corregir los datos del documento</summary>
          <form action={corregirDocProveedor} className="erp-formulario" style={{ marginTop: 12 }}>
            <input type="hidden" name="id" value={d.id} /><input type="hidden" name="volver" value={volver} />
            <CamposDoc d={{ ...d, motivo: null }} moneda={d.moneda} />
            <div><Confirmar texto="Guardar corrección" claseBoton="boton" motivo titulo={`Corregir ${nombre.toLowerCase()}`} detalle="El registro anterior queda sin efecto y a la vista. El corregido conserva la distribución." confirmar="Guardar corrección" /></div>
          </form>
        </details>
      )}
      {d.cambios.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Historial de la distribución</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Asignado</th><th>Obligación</th><th className="num">Importe</th><th>Estado</th></tr></thead>
            <tbody>{d.cambios.map((c, i) => (
              <tr key={i}><td>{fechaHoraBo(c.asignado_en)}<span className="erp-secundario">{c.asigno}</span></td><td>{c.obligacion}</td><td className="num">{m(c.monto)}</td>
                <td>{c.quitado_en ? <><Chip>Cambiado</Chip><span className="erp-secundario">{fechaHoraBo(c.quitado_en)}{c.quito ? ` · ${c.quito}` : ''} · {c.motivo}</span></> : c.anulada ? <Chip tono="espera">Obligación anulada</Chip> : d.anulado_en ? <Chip>Sin efecto</Chip> : <Chip tono="ok">Vigente</Chip>}</td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
    </>
  );
}
