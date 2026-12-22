import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { leerYo, num } from '@/lib/erp';
import { enMinuscula, filtrarRegularizacion, resumenRegularizacion, resumenSeguidas, VISTAS_REGULARIZACION, type AnticipoPendiente, type ComprasSeguidas, type OpcionesCompra, type Politica, type Regularizacion } from '@/lib/controlDocumental';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip, Menu } from '../../Controles';
import Confirmar from '../../Confirmar';
import { asignarRegularizacion, cumplirDocumento, descumplirDocumento } from '../../acciones';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/compras/regularizacion';
const TITULO = 'Regularización de pagos';
const ESTADO = { pendiente: ['espera', 'Pendiente'], vencido: ['error', 'Vencida'], regularizado: ['ok', 'Regularizada'] } as const;

/** Compras y Acopio › Regularización de pagos: lo ya pagado a lo que le falta un documento, con responsable y plazo. */
export default async function PaginaRegularizacion({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; ok?: string; error?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data, error }, ant, pol, opc, yoB, seg] = await Promise.all([
    supabase.rpc('erp_regularizacion_lista'), supabase.rpc('erp_anticipos_pendientes'), supabase.rpc('erp_doc_politica_ver'), supabase.rpc('erp_compra_opciones'), supabase.rpc('erp_yo'), supabase.rpc('erp_compras_seguidas'),
  ]);
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  if (error) return <><AvisoLectura /><Encabezado titulo={TITULO} /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const todas = (data ?? []) as Regularizacion[];
  const filas = filtrarRegularizacion(todas, q);
  const anticipos = (ant.data ?? []) as AnticipoPendiente[];
  const seguidas = (seg.data ?? []) as ComprasSeguidas[];
  const politica = pol.data as Politica | null;
  const usuarios = (opc.data as OpcionesCompra | null)?.usuarios ?? [];
  const esGerente = leerYo(yoB.data).cargo === 'gerente_general';
  const r = resumenRegularizacion(todas, anticipos);
  const dinero = (x: [Parameters<typeof monto>[1], number][]) => x.map(([m, v]) => monto(v, m)).join(' · ') || '—';
  const volver = `${RUTA}${q.ver ? `?ver=${encodeURIComponent(q.ver)}` : ''}`;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Pagos hechos a los que todavía les falta un documento.">
        <Link className="boton secundario erp-boton-link" href="/erp/compras/politica">Política documental</Link>
        <Link className="boton secundario erp-boton-link" href="/erp/pagos">Pagos y anticipos</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Un pago entra aquí solo, al marcarse como pagado, si le falta algo de lo que pide su categoría. Sale cuando el documento queda registrado.</p>
        <p>La factura, la liquidación y el recibo se registran en la compra o el lote, una sola vez por CUF. Aquí se anota lo que no tiene otra pantalla, como el recibo de un pago en efectivo.</p>
        <p>Administración asigna quién regulariza. La excepción la autoriza el Gerente General.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {politica && !politica.vigente_desde ? <p className="erp-aviso" role="status">La política documental está en revisión: estos plazos avisan, no frenan ningún pago.</p> : null}
      <section className="erp-cifras" aria-label="Resumen">
        <div className="erp-cifra"><span>Pagos con documentos pendientes</span><strong>{r.abiertas}</strong><small>{dinero(r.importe)}</small></div>
        <div className={`erp-cifra${r.vencidas ? ' alerta' : ''}`}><span>Fuera de plazo</span><strong>{r.vencidas}</strong><small>{dinero(r.importeVencido)}</small></div>
        <div className="erp-cifra"><span>Anticipos por aplicar o rendir</span><strong>{ant.error ? 'Sin dato' : r.anticipos}</strong><small>{dinero(r.importeAnticipos)}</small></div>
      </section>
      <form className="erp-filtros-cartera" action={RUTA} role="search" key={JSON.stringify(q)}>
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Pago, proveedor, compra o responsable" aria-label="Pago, proveedor, compra o responsable" />
        <label>Ver<select name="ver" defaultValue={q.ver ?? ''}>{VISTAS_REGULARIZACION.map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{todas.length === 0 ? 'Ningún pago tiene documentos pendientes.' : 'No hay pagos con ese filtro.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Pago y proveedor</th><th>Falta</th><th className="num">Pagado</th><th>Regulariza</th><th>Fecha límite</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{filas.map((f) => {
              const [tono, texto] = ESTADO[f.estado];
              const enlace = f.origen_id && f.origen_tipo && f.origen_tipo !== 'apertura' ? `/erp/documento?tipo=${f.origen_tipo}&id=${f.origen_id}` : null;
              const critico = f.pendientes.some((p) => p.si_falta === 'bloqueado');
              return (
                <tr key={f.pago_id}>
                  <td><strong>{f.codigo}</strong> · <Link href={`/erp/terceros/${f.tercero_id}`}>{f.tercero}</Link>
                    <span className="erp-secundario">{fechaCorta(f.fecha)} · {f.categoria} · {enlace ? <Link href={enlace}>{f.operacion}</Link> : f.operacion}</span>
                    {f.historial.length ? <details className="erp-detalle"><summary>Historial</summary>{f.historial.map((h, i) => <span key={i} className="erp-secundario">{fechaHoraBo(h.en)} · {h.quien ?? 'Sistema'} · {h.detalle}</span>)}</details> : null}</td>
                  <td>{f.pendientes.length ? f.pendientes.map((p) => <span key={p.codigo} className="erp-linea">{p.titulo}</span>) : 'Nada'}
                    {f.cumplidos.map((c) => <span key={c.codigo} className="erp-secundario">Registrado: {c.referencia}</span>)}</td>
                  <td className="num"><strong>{monto(num(f.monto), f.moneda)}</strong></td>
                  <td>{f.responsable ?? <Chip tono="espera">Sin asignar</Chip>}{f.motivo ? <span className="erp-secundario">{f.motivo}</span> : null}
                    {f.autorizo ? <span className="erp-secundario">Excepción autorizada por {f.autorizo}</span> : null}</td>
                  <td><Chip tono={tono}>{texto}</Chip>{f.estado === 'regularizado' ? null : <span className="erp-secundario">{fechaHoraBo(f.limite)}{f.atraso > 0 ? ` · ${f.atraso} ${f.atraso === 1 ? 'día' : 'días'} de atraso` : ''}{f.urgente ? ' · urgente' : ''}</span>}</td>
                  <td><div className="erp-acciones-fila"><Menu>
                    {enlace && f.pendientes.some((p) => p.codigo === 'respaldo_fiscal') ? <Link href={enlace}>Registrar la factura o el recibo</Link> : null}
                    {f.pendientes.filter((p) => p.manual).map((p) => (
                      <form key={p.codigo} action={cumplirDocumento}><input type="hidden" name="id" value={f.pago_id} /><input type="hidden" name="codigo" value={p.codigo} /><input type="hidden" name="volver" value={volver} />
                        <Confirmar texto={`Registrar ${enMinuscula(p.titulo)}`} titulo={`${p.titulo} de ${f.codigo}`} confirmar="Registrar">
                          <label className="erp-campo">Número o referencia<input name="referencia" required minLength={3} maxLength={200} /></label></Confirmar></form>
                    ))}
                    {f.pendientes.length ? (
                      <form action={asignarRegularizacion}><input type="hidden" name="id" value={f.pago_id} /><input type="hidden" name="volver" value={volver} />
                        <Confirmar texto={esGerente && !critico && !f.autorizo ? 'Autorizar la excepción' : 'Asignar responsable'} motivo titulo={`Regularización de ${f.codigo}`} confirmar="Guardar"
                          detalle={`Falta: ${f.pendientes.map((p) => enMinuscula(p.titulo)).join('; ')}.`}>
                          <label className="erp-campo">Quién lo regulariza<select name="responsable" required defaultValue={f.responsable_id ?? ''}><option value="" disabled>Elija…</option>{usuarios.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
                          {esGerente && !critico && !f.autorizo ? <input type="hidden" name="autoriza" value="si" /> : null}</Confirmar></form>
                    ) : null}
                    {f.cumplidos.map((c) => (
                      <form key={c.codigo} action={descumplirDocumento}><input type="hidden" name="id" value={f.pago_id} /><input type="hidden" name="codigo" value={c.codigo} /><input type="hidden" name="volver" value={volver} />
                        <Confirmar texto={`Quitar «${c.referencia.slice(0, 24)}»`} peligro motivo titulo="Quitar el documento registrado" detalle="Vuelve a quedar pendiente. El cambio se ve en el historial." confirmar="Quitar" /></form>
                    ))}
                  </Menu></div></td>
                </tr>
              );
            })}</tbody>
            <tfoot><tr><td colSpan={6}>{filas.length} de {todas.length} pagos</td></tr></tfoot>
          </table></div>
        )}
      </section>
      {anticipos.length > 0 && (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Anticipos por aplicar o rendir</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Entregado</th><th>A quién</th><th>Anticipo</th><th className="num">Importe</th><th className="num">Por aplicar</th></tr></thead>
            <tbody>{anticipos.map((a, i) => (
              <tr key={i}><td>{fechaCorta(a.fecha)}</td><td><Link href={`/erp/terceros/${a.tercero_id}`}>{a.tercero}</Link></td><td>{a.documento}</td><td className="num">{monto(num(a.importe), a.moneda)}</td><td className="num"><strong>{monto(num(a.saldo), a.moneda)}</strong></td></tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
      <section className="erp-tarjeta erp-tarjeta-tabla" id="seguidas">
        <div className="erp-tarjeta-cabeza"><h2>Compras seguidas al mismo proveedor</h2>{politica ? <span className="erp-secundario">Desde {politica.compras_fraccion} compras en {politica.dias_fraccion} días · últimos 90 días</span> : null}</div>
        {seg.error ? <p className="erp-aviso error" role="alert">{mensajeError(seg.error)}</p> : seguidas.length === 0 ? <p className="erp-vacio">No hay compras seguidas.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Proveedor</th><th>Fechas</th><th className="num">Compras</th><th className="num">Suman</th><th>Compró</th><th>Documentos pendientes</th></tr></thead>
            <tbody>{seguidas.map((x) => {
              const s = resumenSeguidas(x);
              return (
                <tr key={`${x.tercero_id}${x.hasta}`}>
                  <td><Link href={`/erp/terceros/${x.tercero_id}`}>{x.tercero}</Link>
                    {x.posible ? <span className="erp-linea"><Chip tono="espera">Posible fraccionamiento: revisar</Chip></span> : null}
                    <details className="erp-detalle"><summary>Ver las compras</summary>{x.compras.map((c) => <span key={c.id} className="erp-secundario"><Link href={`/erp/compras/${c.id}`}>Compra {c.numero}</Link> · {fechaCorta(c.fecha)} · {monto(num(c.total), c.moneda)}</span>)}</details></td>
                  <td>{fechaCorta(x.desde)}{x.desde === x.hasta ? null : ` al ${fechaCorta(x.hasta)}`}</td>
                  <td className="num">{x.operaciones}</td>
                  <td className="num"><strong>{monto(num(x.importe_bs), 'BOB')}</strong>{x.posible ? <span className="erp-secundario">Menores: {monto(num(x.menores_bs), 'BOB')}</span> : null}</td>
                  <td>{s.responsables.join(', ') || '—'}</td>
                  <td>{s.pendientes.length ? s.pendientes.map(([t, n]) => <span key={t} className="erp-linea">{t}{x.operaciones > 1 ? ` (${n})` : ''}</span>) : 'Ninguno'}</td>
                </tr>
              );
            })}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
