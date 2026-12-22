import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { leerCuotas } from '@/lib/cobranzasServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { monto, TERMINOS, type Moneda } from '@/lib/cobranzas';
import { disponibleNota, ESTADO_DOCUMENTO, leerFacturasPedido, MOTIVOS_NOTA, NOMBRE_MOTIVO, resumenFacturasPedido } from '@/lib/ventas';
import FormularioAccion from '@/componentes/FormularioAccion';
import FormularioFactura from './FormularioFactura';
import { anularFactura, completarFactura, registrarNotaCredito } from '../../acciones';

export const dynamic = 'force-dynamic';

/** ERP E4a (diseño «Ventas - E4 facturas del pedido»): la factura como documento propio, unida a las cuotas del pedido. */
export default async function PaginaFacturasPedido({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  const volver = `/pedidos/${id}`;
  if (!permisos.veCobranzas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Facturas del pedido</h1><p>Las facturas las ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href={volver}>Volver al pedido</Link></section></>;
  }
  const [{ data: ped }, { data: cond }, { data: cq }, { data: fp, error }] = await Promise.all([
    supabase.from('pedidos').select('id, codigo, toneladas, estado, cliente_id, clientes(razon_social)').eq('id', id).maybeSingle(),
    supabase.from('condiciones_pedido').select('precio_t, moneda, terminos_pago').eq('pedido_id', id).maybeSingle(),
    supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: id }),
    supabase.rpc('facturas_pedido', { p_pedido: id }),
  ]);
  if (!ped) notFound();
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Facturas del pedido</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const p = ped as unknown as { id: string; codigo: string; toneladas: number; estado: string; cliente_id: string; clientes: { razon_social: string } | null };
  const c = cond as { precio_t: number | null; moneda: Moneda; terminos_pago: string } | null;
  const datos = leerFacturasPedido(fp) ?? { documentos: [], envios: [] };
  const { data: puede } = await supabase.rpc('ventas_puede_registrar', { p_cliente: p.cliente_id });
  const registra = puede === true;
  const hoy = hoyLaPaz();
  const cuotas = leerCuotas(cq).filter((q) => q.pedido_id === id);
  const moneda: Moneda = c?.moneda ?? cuotas[0]?.moneda ?? 'USD';
  const sinFactura = cuotas.filter((q) => !q.factura_numero);
  const porFacturar = sinFactura.reduce((s, q) => s + q.monto, 0);
  const valor = cuotas.reduce((s, q) => s + q.monto, 0);
  const r = resumenFacturasPedido(valor, datos.documentos, porFacturar, datos.envios);
  const facturas = datos.documentos.filter((d) => d.tipo === 'factura');
  const notas = datos.documentos.filter((d) => d.tipo === 'nota_credito');
  const vigentes = facturas.filter((d) => d.estado === 'vigente');
  const numeroDe = new Map(facturas.map((d) => [d.id, d.numero]));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cobranzas pagina-ventas">
      <div className="cabecera-pagina cob-cabecera">
        <div>
          <p className="migas">Pedidos · {p.codigo} · {p.clientes?.razon_social ?? ''} · {Number(p.toneladas).toLocaleString('es-BO')} t{c?.terminos_pago ? ` · ${TERMINOS[c.terminos_pago] ?? c.terminos_pago}` : ''}</p>
          <h1>Facturas del pedido</h1>
          <p className="ayuda">La factura se une a las cuotas del pedido: no crea deuda nueva. Lo facturado nunca pasa lo que vale el pedido.</p>
        </div>
        <div className="botones">
          <Link className="boton secundario" href={`/cobranzas/pedido/${id}`}>Cuotas</Link>
          <Link className="boton secundario" href={volver}>Volver al pedido</Link>
        </div>
      </div>

      <section className="ven-cifras" aria-label="Resumen">
        <div className="ven-cifra"><span>Valor en cuotas</span><strong>{monto(r.valor, moneda)}</strong></div>
        <div className="ven-cifra"><span>Facturado</span><strong>{monto(r.facturado, moneda)}</strong><small>{r.facturas} factura{r.facturas === 1 ? '' : 's'}</small></div>
        <div className={`ven-cifra${r.porFacturar > 0 ? ' ven-ambar' : ''}`}><span>Falta facturar</span><strong>{monto(r.porFacturar, moneda)}</strong></div>
        <div className="ven-cifra"><span>Notas de crédito</span><strong>{monto(r.notas, moneda)}</strong></div>
        <div className={`ven-cifra${r.enviosSinFactura > 0 ? ' ven-ambar' : ''}`}><span>Despachado sin factura</span><strong>{r.toneladasSinFactura.toLocaleString('es-BO')} t</strong><small>{r.enviosSinFactura} envío{r.enviosSinFactura === 1 ? '' : 's'}</small></div>
      </section>
      {!r.cuadra && <p className="mensaje-error">Control: lo facturado más lo que falta facturar no cuadra con las cuotas. Revise las cuotas del pedido.</p>}
      {!cuotas.length && <p className="mensaje-error">El pedido no tiene cuotas: genérelas desde la tarjeta «Pagos» del pedido antes de facturar.</p>}

      <section className="tarjeta">
        <h2>Documentos</h2>
        {!datos.documentos.length ? <p className="ayuda">Aún no hay facturas de este pedido.</p> : (
          <div className="tabla-envoltorio">
            <table className="tabla ven-tabla">
              <thead><tr><th>Documento</th><th>Fecha</th><th>Cuotas · envíos</th><th>DEX</th><th className="num">Monto</th><th>Estado</th><th /></tr></thead>
              <tbody>
                {datos.documentos.map((d) => {
                  const est = ESTADO_DOCUMENTO[d.estado];
                  return (
                    <tr key={d.id} className={d.estado === 'anulada' || d.estado === 'rechazada' ? 'ven-apagada' : undefined}>
                      <td>
                        <strong>{d.tipo === 'factura' ? 'Factura' : 'Nota de crédito'} {d.numero}</strong>
                        {d.tipo === 'nota_credito' && <small>De la factura {numeroDe.get(d.factura_id ?? '') ?? ''} · {d.motivo ? NOMBRE_MOTIVO[d.motivo] : ''}{d.a_favor > 0 ? ` · ${monto(d.a_favor, d.moneda)} a favor del cliente` : ''}</small>}
                        {d.origen !== 'sistema' && <small>Anotada antes en la cuota</small>}
                        {d.anulado_motivo && <small>Anulada: {d.anulado_motivo}</small>}
                        {d.nota && <small>{d.nota}</small>}
                      </td>
                      <td>{formatoFecha(d.fecha)}</td>
                      <td>
                        {d.cuotas.map((q) => `Cuota ${q.numero}${q.vence_el ? ` (vence ${formatoFecha(q.vence_el)})` : ''}`).join(', ') || '—'}
                        {d.envios.length > 0 && <small>Envíos {d.envios.join(', ')}</small>}
                      </td>
                      <td>{d.dex_numero ? `${d.dex_numero}${d.dex_fecha ? ` · ${formatoFecha(d.dex_fecha)}` : ''}` : d.tipo === 'factura' ? '—' : ''}</td>
                      <td className="num">{d.tipo === 'nota_credito' ? '−' : ''}{monto(d.monto, d.moneda)}</td>
                      <td><span className={`ven-estado ven-${est.tono}`}>{est.texto}</span></td>
                      <td className="ven-acciones">
                        {d.archivo_ruta && <a href={`/cobranzas/facturas/archivo/${d.id}`} target="_blank" rel="noreferrer">Ver archivo</a>}
                        {registra && d.tipo === 'factura' && d.estado === 'vigente' && !d.dex_numero && (
                          <details className="ven-plegable"><summary>Anotar DEX</summary>
                            <FormularioAccion accion={completarFactura.bind(null, d.id)} boton="Guardar DEX" claseBoton="boton boton-chico">
                              <label>Número del DEX<input name="dex_numero" maxLength={40} required /></label>
                              <label>Fecha<input name="dex_fecha" type="date" max={hoy} /></label>
                            </FormularioAccion>
                          </details>
                        )}
                        {permisos.gestionaCobranzas && d.tipo === 'factura' && d.estado === 'vigente' && d.origen !== 'migracion' && (
                          <FormularioAccion accion={anularFactura.bind(null, d.id)} boton="Anular" claseBoton="boton boton-chico secundario"
                            confirmar={{ titulo: `¿Anular la factura ${d.numero}?`, texto: 'Sus cuotas vuelven a «por facturar» y conservan sus pagos.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                            <span />
                          </FormularioAccion>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {registra && cuotas.length > 0 && (
        <section className="tarjeta">
          <h2>Registrar factura</h2>
          <FormularioFactura pedido={id} cliente={p.cliente_id} moneda={moneda} precio={c?.precio_t != null ? Number(c.precio_t) : null}
            porFacturar={porFacturar} hoy={hoy} envios={datos.envios}
            cuotas={sinFactura.map((q) => ({ id: q.id, numero: q.numero, monto: q.monto, termino: q.termino, vence_regla: q.vence_regla, pagado: q.pagado }))} />
        </section>
      )}

      {registra && vigentes.length > 0 && (
        <section className="tarjeta">
          <h2>Nota de crédito</h2>
          <p className="ayuda">Baja la deuda de una factura (merma, precio, calidad, devolución o error). Queda POR APROBAR: la aprueba gerencia, otra persona. Si la factura ya está pagada, la diferencia queda a favor del cliente.</p>
          <FormularioAccion accion={registrarNotaCredito} boton="Registrar nota de crédito" clase="ven-form">
            <div className="ven-form-fila">
              <label>Factura
                <select name="factura_id" required defaultValue="">
                  <option value="" disabled>Elija…</option>
                  {vigentes.map((f) => <option key={f.id} value={f.id}>{f.numero} · queda {monto(disponibleNota(f, notas), f.moneda)}</option>)}
                </select>
              </label>
              <label>Número de la nota<input name="numero" maxLength={40} required /></label>
              <label>Fecha<input name="fecha" type="date" max={hoy} defaultValue={hoy} required /></label>
            </div>
            <div className="ven-form-fila">
              <label>Motivo
                <select name="motivo_nota" required defaultValue="">
                  <option value="" disabled>Elija…</option>
                  {MOTIVOS_NOTA.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </label>
              <label>Monto ({moneda === 'USD' ? 'US$' : 'Bs'})<input name="monto" inputMode="decimal" required /></label>
            </div>
            <label>Nota (obligatoria con motivo «Otro»)<input name="nota" maxLength={300} /></label>
          </FormularioAccion>
        </section>
      )}
    </div>
    </>
  );
}
