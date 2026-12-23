import Link from 'next/link';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { num } from '@/lib/erp';
import { diferenciaDocs, identificacion, respaldoIncompleto, TIPOS_DOC, type FichaObligacion } from '@/lib/recorridoCompras';
import { Chip } from '../Controles';
import BotonEnviar from '../Envio';
import CamposDoc from './CamposDoc';
import { registrarDocProveedor } from '../acciones';

/** F4 · Deuda, anticipos y pagos de una obligación con proveedor, y los documentos que la respaldan. */
export default function Respaldo({ o, registra }: { o: FichaObligacion; registra: boolean }) {
  const volver = `/erp/documento?tipo=${o.tipo}&id=${o.id}`;
  const m = o.moneda;
  const vigentes = o.docs.filter((d) => !d.anulado_en);
  const comparables = vigentes.filter((d) => d.tipo !== 'retencion');
  const dif = diferenciaDocs({ deuda: o.deuda, docs_otra_moneda: comparables.some((d) => d.moneda !== m), docs_monto: comparables.length ? comparables.reduce((t, d) => t + num(d.asignado), 0) : null });
  const falta = respaldoIncompleto({ ...o, docs_tipos: vigentes.map((d) => d.tipo), factura_recepcion: o.facturas_recepcion[0] ?? null });
  const cifra = (v: number | null) => (v === null || !m ? 'Sin determinar' : monto(num(v), m));
  return (
    <>
      <section className="erp-cifras" aria-label="Deuda y pagos">
        <div className="erp-cifra"><span>Deuda reconocida</span><strong>{cifra(o.deuda)}</strong></div>
        <div className="erp-cifra"><span>Anticipos aplicados</span><strong>{m ? monto(num(o.anticipos), m) : '—'}</strong></div>
        <div className="erp-cifra"><span>Pagado</span><strong>{m ? monto(num(o.pagado), m) : '—'}</strong></div>
      </section>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Documentos del proveedor</h2>{o.facturas_recepcion.length > 0 ? <span className="ayuda">Anotada en la compra: {o.facturas_recepcion.join(', ')}</span> : null}</div>
        {dif ? <p className="erp-aviso espera" style={{ margin: 12 }}>{dif > 0 ? `Los documentos asignados pasan en ${m && monto(dif, m)} a la deuda reconocida.` : `Falta respaldar ${m && monto(-dif, m)} de la deuda reconocida.`} La deuda no cambia sola.</p> : null}
        {falta ? <p className="erp-aviso espera" style={{ margin: 12 }}>{falta}. Es un aviso: no impide el pago.</p> : null}
        {o.docs.length === 0 ? <p className="erp-vacio">Sin documentos registrados.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Documento</th><th className="num">Para esta obligación</th><th className="num">Total del documento</th><th>Registró</th><th>Estado</th></tr></thead>
            <tbody>{o.docs.map((d, i) => (
              <tr key={d.id + i}><td>{fechaCorta(d.fecha)}</td><td>{registra ? <Link href={`/erp/compras/documentos?doc=${d.id}`}><strong>{TIPOS_DOC[d.tipo]} {d.numero}</strong></Link> : <strong>{TIPOS_DOC[d.tipo]} {d.numero}</strong>}<span className="erp-secundario">{[identificacion(d), d.nota].filter(Boolean).join(' · ')}</span></td>
                <td className="num">{monto(num(d.asignado), d.moneda)}</td><td className="num">{monto(num(d.monto), d.moneda)}{!d.anulado_en && num(d.pendiente) > 0 ? <span className="erp-secundario">Sin distribuir {monto(num(d.pendiente), d.moneda)}</span> : null}</td><td>{d.quien ?? '—'}</td>
                <td>{d.anulado_en ? <><Chip>Sin efecto</Chip><span className="erp-secundario">{d.motivo}</span></> : <Chip tono="ok">Vigente</Chip>}</td></tr>
            ))}</tbody>
          </table></div>
        )}
        {registra && (
          <details className="erp-detalle" style={{ padding: 12 }}><summary>Registrar un documento recibido</summary>
            <form action={registrarDocProveedor} className="erp-formulario" style={{ marginTop: 12 }}>
              <input type="hidden" name="origen_tipo" value={o.tipo} /><input type="hidden" name="origen" value={o.id} /><input type="hidden" name="volver" value={volver} />
              <p className="ayuda" style={{ margin: 0 }}>Cada documento se registra una sola vez. Si respalda varias compras, escriba aquí la parte de esta y distribuya el resto después.</p>
              <CamposDoc moneda={m ?? 'BOB'}><label className="erp-campo">Parte para {o.documento}<input name="parte" inputMode="decimal" placeholder="Todo el importe" /></label></CamposDoc>
              <div><BotonEnviar texto="Registrar documento" className="boton" /></div>
            </form>
          </details>
        )}
      </section>
    </>
  );
}
