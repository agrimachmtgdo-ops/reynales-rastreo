import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { condicionFiscal, enCampo, estadoVinculacion, importe, kilos } from '@/lib/gd/textos';
import { Chip } from '../../(panel)/erp/Controles';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { confirmarVinculo, desvincular, enlazar, estadoSin, guardarDetalle, rechazarVinculo, rectificarFactura, registrarFactura, validarFactura } from '../acciones';
import CargarArchivo from '../CargarArchivo';
import Dialogo from '../Dialogo';
import VerArchivo from '../VerArchivo';
import Correcciones, { Fuentes } from './Correcciones';
import LeerFactura from './LeerFactura';
import Renglones from './Renglones';
import { versiones, type Contexto, type Factura, type Linea, type Vinculacion } from './tipos';

/** Facturas del SIN de este expediente: identidad (NIT y CUF), validación, vigencia ante el SIN y vinculación con Finanzas. */
export default async function Facturas({ c, productos, nombre }: { c: Contexto; productos: { id: string; nombre: string }[]; nombre: (id: string | null) => string }) {
  const supabase = await crearClienteServidor();
  const [{ data }, detalle] = await Promise.all([c.yo.valida && c.editable && c.facturas.length ? supabase.rpc('gd_enlazables', { p_expediente: c.expediente.id, p_tipo: 'factura_erp' }) : Promise.resolve({ data: [] }),
    c.facturas.length ? supabase.from('gd_factura_lineas').select('id, factura_id, renglon, clase, codigo, descripcion, producto_id, unidad, cantidad, kg_unidad, kg, precio, descuento, importe').in('factura_id', c.facturas.map((f) => f.id)).eq('activo', true).order('renglon') : Promise.resolve({ data: [] })]);
  const lineas = (detalle.data ?? []) as (Linea & { id: string })[]; const exportacion = c.expediente.mercado === 'exportacion';
  const deFinanzas = (data ?? []) as { id: string; texto: string; detalle: string }[];
  const vivas = c.facturas.filter((f) => f.etapa !== 'descartada');
  return (
    <>
      {vivas.length === 0 ? <section className="erp-tarjeta"><p className="erp-vacio">Todavía no hay facturas. Se puede trabajar el expediente sin ella y registrarla cuando se emita.</p></section> : null}
      {vivas.length ? <Fuentes expediente={c.expediente.id} /> : null}
      {vivas.map((f) => <Tarjeta key={f.id} f={f} c={c} v={c.vinculacion.find((x) => x.factura_id === f.id)} deFinanzas={deFinanzas} lineas={lineas.filter((x) => x.factura_id === f.id)} productos={productos} nombre={nombre} />)}
      {c.editable ? <LeerFactura expediente={c.expediente.id} exportacion={exportacion} productos={productos} recibe={c.yo.recibe_archivos} /> : null}
      {c.editable ? (
        <details className="gd-plegable"><summary>Registrar una factura a mano</summary>
          <FormularioAccion accion={registrarFactura} boton="Registrar factura"><input type="hidden" name="expediente" value={c.expediente.id} /><Campos exportacion={exportacion} /></FormularioAccion>
        </details>) : null}
    </>
  );
}

const IMPORTES = [['mercaderia', 'Mercadería'], ['flete_nacional', 'Flete nacional'], ['flete_internacional', 'Flete internacional'], ['otros_gastos', 'Otros gastos'], ['descuento', 'Descuento'], ['tipo_cambio', 'Tipo de cambio']] as const;
function Campos({ f, exportacion }: { f?: Factura; exportacion: boolean }) {
  const antes = (k: string, v: unknown) => (f ? <input type="hidden" name={`${k}_antes`} value={v === null || v === undefined ? '' : String(v)} /> : null);
  const desglose = exportacion || !!f?.mercaderia;
  return (
    <div className="erp-rejilla">
      <label className="erp-campo ancho">Código de autorización (CUF)<input className="gd-cuf" name="cuf" maxLength={200} defaultValue={f?.cuf_leido ?? ''} autoComplete="off" /><small>Está debajo del número de factura. Con el NIT del emisor identifica la factura.</small></label>{antes('cuf', f?.cuf_leido)}
      <label className="erp-campo">NIT del emisor<input name="emisor_nit" inputMode="numeric" maxLength={13} defaultValue={f?.emisor_nit ?? ''} /></label>{antes('emisor_nit', f?.emisor_nit)}
      <label className="erp-campo">Número de factura<input name="numero" maxLength={30} defaultValue={f?.numero ?? ''} /></label>{antes('numero', f?.numero)}
      <CampoFecha nombre="fecha_emision" etiqueta="Fecha de emisión" valor={f?.fecha_emision ?? null} obligatorio={false} />{antes('fecha_emision', f?.fecha_emision)}
      <label className="erp-campo">Moneda<select name="moneda" defaultValue={f?.moneda ?? (exportacion ? 'USD' : 'BOB')}><option value="BOB">Bolivianos (BOB)</option><option value="USD">Dólares (USD)</option></select></label>{antes('moneda', f?.moneda)}
      <label className="erp-campo">Total<input name="total" inputMode="decimal" maxLength={20} defaultValue={enCampo(f?.total)} /></label>{antes('total', f?.total)}
      <label className="erp-campo doble">Comprador<input name="comprador" maxLength={200} defaultValue={f?.comprador ?? ''} /></label>{antes('comprador', f?.comprador)}
      <label className="erp-campo">NIT o documento del comprador<input name="comprador_nit" maxLength={30} defaultValue={f?.comprador_nit ?? ''} /></label>{antes('comprador_nit', f?.comprador_nit)}
      {desglose ? IMPORTES.map(([k, x]) => <span key={k} style={{ display: 'contents' }}><label className="erp-campo">{x}<input name={k} inputMode="decimal" maxLength={20} defaultValue={enCampo(f?.[k])} /></label>{antes(k, f?.[k])}</span>) : null}
    </div>
  );
}

const CLASE: Record<number, string> = { 1: 'Venta nacional', 3: 'Comercial de exportación' };
/** Productos de la factura con sus kilos, y el formulario para completarlos. */
function Detalle({ f, lineas, productos, editable, contable, ocultos, exportacion }: { f: Factura; lineas: Linea[]; productos: { id: string; nombre: string }[]; editable: boolean; contable: boolean; ocultos: React.ReactNode; exportacion: boolean }) {
  const nombre = (id: string | null) => productos.find((p) => p.id === id)?.nombre;
  const puede = editable && (f.etapa !== 'validada' || contable);
  return (
    <>
      {lineas.length ? (
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
          <thead><tr><th>Producto</th><th className="num">Cantidad</th><th className="num">Precio</th><th className="num">Importe</th><th className="num">Kilos</th></tr></thead>
          <tbody>{lineas.map((x) => (
            <tr key={x.renglon}><td>{x.descripcion}<br /><small className={x.clase === 'producto' && !x.producto_id ? 'gd-alerta' : undefined}>{x.clase === 'servicio' ? 'Servicio: no suma kilos vendidos' : nombre(x.producto_id) ?? 'Falta relacionarlo con un producto del ERP'}</small></td>
              <td className="num" data-t="Cantidad">{Number(x.cantidad).toLocaleString('es-BO', { maximumFractionDigits: 5 })} {x.unidad?.toLowerCase()}</td><td className="num" data-t="Precio">{importe(x.precio)}</td><td className="num" data-t="Importe">{importe(x.importe)}</td><td className="num" data-t="Kilos">{x.clase === 'servicio' ? '—' : x.kg === null ? 'Faltan' : kilos(x.kg)}</td></tr>))}</tbody></table></div>)
        : <p className="ayuda">Falta el detalle de productos: sin él la factura no se cuenta en las ventas facturadas.</p>}
      {puede ? (
        <details className="gd-plegable"><summary>{lineas.length ? 'Corregir el detalle de productos' : 'Escribir el detalle de productos'}</summary>
          <FormularioAccion accion={guardarDetalle} boton="Guardar detalle">{ocultos}
            <Renglones key={f.revision} productos={productos} iniciales={lineas.map((x) => ({ clase: x.clase, codigo: x.codigo ?? '', descripcion: x.descripcion, producto_id: x.producto_id ?? '', unidad: x.unidad ?? '', cantidad: enCampo(x.cantidad), kg_unidad: enCampo(x.kg_unidad), precio: enCampo(x.precio), descuento: Number(x.descuento) ? enCampo(x.descuento) : '', importe: enCampo(x.importe) }))} />
            <div className="erp-rejilla tres">
              {exportacion ? <><label className="erp-campo">Total en bolivianos<input name="total_bob" inputMode="decimal" maxLength={20} defaultValue={enCampo(f.total_bob)} /></label><label className="erp-campo">Incoterm<input name="incoterm" maxLength={20} defaultValue={f.incoterm ?? ''} /></label></> : null}
              {lineas.length || f.etapa === 'validada' ? <label className="erp-campo ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label> : null}
            </div></FormularioAccion></details>) : null}
    </>
  );
}

function Tarjeta({ f, c, v, deFinanzas, lineas, productos, nombre }: { f: Factura; c: Contexto; v?: Vinculacion; deFinanzas: { id: string; texto: string; detalle: string }[]; lineas: (Linea & { id: string })[]; productos: { id: string; nombre: string }[]; nombre: (id: string | null) => string }) {
  const { yo, editable, expediente: e } = c;
  const doc = c.documentos.find((d) => d.id === f.documento_id); const vs = versiones(doc); const titulo = `Factura ${f.numero ?? 'sin número'}`;
  const fiscal = condicionFiscal(v?.condicion_fiscal); const enlace = estadoVinculacion(v?.estado);
  const ocultos = <><input type="hidden" name="id" value={f.id} /><input type="hidden" name="revision" value={f.revision} /><input type="hidden" name="expediente" value={e.id} /></>;
  const vinculo = v?.vinculo_id ? <><input type="hidden" name="id" value={v.vinculo_id} /><input type="hidden" name="expediente" value={e.id} /></> : null;
  const activo = !!v && ['provisional', 'observada', 'confirmada'].includes(v.estado);
  const evidencias = c.documentos.filter((d) => d.tipo === 'reporte_sin' && d.estado === 'activo' && d.gd_versiones.length);
  const enFinanzas = c.enlaces.find((x) => x.id === v?.vinculo_id);
  const reemplazo = c.facturas.find((x) => x.id === f.sustituida_por);
  // Lo que impide validarla se dice en la propia factura, no solo en Observaciones. Lo de Finanzas se resuelve al enlazar.
  const trabas = f.etapa === 'descartada' ? [] : c.observaciones.filter((o) => o.factura_id === f.id && o.estado === 'abierta' && ['critica', 'bloquea'].includes(o.gravedad) && !['importe_distinto_finanzas', 'identidad_distinta_finanzas'].includes(o.regla));
  const partes = IMPORTES.filter(([k]) => k !== 'tipo_cambio' && f[k] !== null);
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza">
        <h2>{titulo}</h2>
        <span className="gd-chips"><Chip tono={fiscal.tono}>{fiscal.texto}</Chip><Chip tono={enlace.tono}>{enlace.texto}</Chip></span>
        <span className="gd-fila-acciones">
          {vs[0] ? <VerArchivo version={vs[0].id} mime={vs[0].mime} titulo={titulo} /> : null}
          {editable ? <Dialogo boton={vs.length ? 'Versión nueva' : 'Cargar archivo'} titulo={titulo} clase={vs.length ? undefined : 'boton boton-chico'}><CargarArchivo expediente={e.id} documento={f.documento_id} hayVersion={vs.length > 0} recibe={yo.recibe_archivos} /></Dialogo> : null}
          {editable && f.etapa !== 'validada' ? <Dialogo boton="Corregir datos" titulo={`Corregir ${titulo.toLowerCase()}`}><FormularioAccion accion={rectificarFactura} boton="Guardar corrección">{ocultos}<Campos f={f} exportacion={e.mercado === 'exportacion'} /><label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}
          {editable && f.etapa === 'registrada' && !trabas.length && (yo.valida || yo.comercial) ? <FormularioAccion accion={validarFactura} boton="Validar" claseBoton="boton boton-chico" confirmar={{ titulo: `¿Validar la ${titulo.toLowerCase()}?`, texto: 'Confirma que los datos coinciden con el archivo.', accion: 'Sí, validar' }}>{ocultos}</FormularioAccion> : null}
        </span>
      </div>
      <div style={{ padding: '10px 14px', display: 'grid', gap: 10 }}>
        <dl className="gd-datos">
          <div style={{ gridColumn: '1 / -1' }}><dt>CUF</dt><dd className="gd-cuf">{f.cuf ?? f.cuf_leido ?? 'Sin CUF'}</dd></div>
          <div><dt>NIT del emisor</dt><dd>{f.emisor_nit ?? '—'}</dd></div><div><dt>Fecha</dt><dd>{fechaBo(f.fecha_emision)}</dd></div>
          <div><dt>Comprador</dt><dd>{f.comprador ?? '—'}</dd></div><div><dt>Total</dt><dd><strong>{importe(f.total, f.moneda)}</strong></dd></div>
          {f.sector ? <div><dt>Clase según el CUF</dt><dd>{CLASE[f.sector] ?? `Otra (sector ${f.sector} del SIN)`}</dd></div> : null}
          {f.moneda === 'USD' && f.total_bob !== null ? <div><dt>En bolivianos</dt><dd>{importe(f.total_bob, 'BOB')}{f.tipo_cambio ? ` · cambio ${f.tipo_cambio}` : ''}</dd></div> : null}
          {partes.length ? <div style={{ gridColumn: '1 / -1' }}><dt>Desglose</dt><dd>{partes.map(([k, x]) => `${x} ${importe(f[k])}`).join(' · ')}</dd></div> : null}
          {reemplazo || f.sustituida_por ? <div><dt>La reemplaza</dt><dd>{reemplazo?.numero ? `Factura ${reemplazo.numero}` : 'Otra factura'}</dd></div> : null}
        </dl>
        {trabas.length ? <div className="erp-aviso error"><strong>No se puede validar todavía</strong><ul className="erp-lista">{trabas.map((o) => <li key={o.id} className="gd-largo">{o.detalle}</li>)}</ul><Link href={`/expedientes/${e.id}?ver=observaciones`}>Ver en Observaciones</Link></div> : null}
        <Detalle f={f} lineas={lineas} productos={productos} editable={editable} contable={yo.valida} ocultos={ocultos} exportacion={e.mercado === 'exportacion'} />
        <Correcciones f={f} lineas={lineas} c={c} nombre={nombre} />
        {v?.condicion_fiscal === 'pendiente_de_comprobacion' ? <p className="erp-aviso espera">Se puede trabajar con ella, pero no cuenta como fiscalmente confirmada hasta que Contabilidad cargue la consulta del SIN.</p> : null}
        {editable && yo.valida && f.cuf ? (
          <details className="gd-plegable"><summary>Estado ante el SIN</summary><div>
            {evidencias.length === 0 ? <p className="ayuda">Para darla por vigente cargue antes la consulta del SIN en Documentos.</p> : null}
            <FormularioAccion accion={estadoSin} boton="Guardar estado">{ocultos}
              <div className="erp-rejilla tres">
                <label className="erp-campo">Estado<select name="estado" defaultValue={f.estado_sin === 'por_confirmar' ? 'vigente' : 'anulada'}><option value="vigente">Vigente</option><option value="anulada">Anulada</option></select></label>
                <label className="erp-campo">Respaldo<select name="evidencia" defaultValue=""><option value="">Sin respaldo</option>{evidencias.map((d) => <option key={d.id} value={d.id}>Consulta {d.numero ?? fechaBo(d.creado_en)}</option>)}</select></label>
                {c.facturas.length > 1 ? <label className="erp-campo">Si se anuló, la reemplaza<select name="sustituta" defaultValue=""><option value="">Ninguna</option>{c.facturas.filter((x) => x.id !== f.id && x.cuf).map((x) => <option key={x.id} value={x.id}>Factura {x.numero}</option>)}</select></label> : null}
                <label className="erp-campo ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Consulta en el portal del SIN" /></label>
              </div></FormularioAccion></div></details>) : null}
        {activo ? (
          <div><strong>{enFinanzas?.texto ? `Factura ${enFinanzas.texto} en Finanzas` : 'Asociada con una factura de Finanzas'}</strong>
            {v!.estado !== 'confirmada' ? <ul className="erp-lista">{[...new Set([...v!.pendientes, ...v!.dudas])].map((x) => <li key={x}>{x}</li>)}{!v!.pendientes.length && !v!.dudas.length ? <li>Falta que Contabilidad la confirme.</li> : null}</ul> : null}
            {editable && yo.valida ? <span className="gd-fila-acciones">
              {v!.estado !== 'confirmada' ? <Dialogo boton="Confirmar" titulo="Confirmar la vinculación" clase="boton boton-chico"><FormularioAccion accion={confirmarVinculo} boton="Confirmar">{vinculo}<label className="erp-campo">Con qué se comprobó<input name="comprobacion" maxLength={300} /><small>Obligatorio si Finanzas no tiene el CUF.</small></label></FormularioAccion></Dialogo> : null}
              {v!.estado !== 'confirmada' ? <Dialogo boton="Rechazar" titulo="Rechazar la vinculación"><FormularioAccion accion={rechazarVinculo} boton="Rechazar">{vinculo}<label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo>
                : <Dialogo boton="Anular vinculación" titulo="Anular la vinculación"><FormularioAccion accion={desvincular} boton="Anular">{vinculo}<label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo>}</span> : null}
          </div>
        ) : editable && yo.valida && f.etapa === 'validada' && f.estado_sin !== 'anulada' ? (
          <details className="gd-plegable"><summary>Asociar con la factura de Finanzas</summary>
            {deFinanzas.length ? <FormularioAccion accion={enlazar} boton="Asociar"><input type="hidden" name="expediente" value={e.id} /><input type="hidden" name="tipo" value="factura_erp" /><input type="hidden" name="factura" value={f.id} />
              <label className="erp-campo">Factura registrada en Finanzas<select name="destino" required defaultValue=""><option value="" disabled>Elija</option>{deFinanzas.map((x) => <option key={x.id} value={x.id}>{x.texto} · {x.detalle}</option>)}</select><small>No cambia nada en Finanzas. Queda provisional hasta que usted la confirme.</small></label></FormularioAccion>
              : <div className="ayuda">Finanzas no tiene facturas de este cliente sin asociar.</div>}</details>) : null}
      </div>
    </section>
  );
}
