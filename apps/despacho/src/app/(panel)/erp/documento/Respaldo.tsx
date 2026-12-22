import { fechaCorta, monto } from '@/lib/tesoreria';
import { hoyLaPaz, num } from '@/lib/erp';
import { diferenciaDocs, TIPOS_DOC, type FichaObligacion } from '@/lib/recorridoCompras';
import { Chip } from '../Controles';
import { Segmentado } from '../Formulario';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import BotonEnviar from '../Envio';
import { anularDocProveedor, registrarDocProveedor } from '../acciones';

const MONEDAS = [['BOB', 'Bolivianos'], ['USD', 'Dólares']] as const;

/** F4 · Deuda, anticipos y pagos de una obligación con proveedor, y los documentos que la respaldan. */
export default function Respaldo({ o, registra }: { o: FichaObligacion; registra: boolean }) {
  const volver = `/erp/documento?tipo=${o.tipo}&id=${o.id}`;
  const m = o.moneda;
  const vigentes = o.docs.filter((d) => !d.anulado_en);
  const comparables = vigentes.filter((d) => d.tipo !== 'retencion');
  const dif = diferenciaDocs({ deuda: o.deuda, docs_otra_moneda: comparables.some((d) => d.moneda !== m), docs_monto: comparables.length ? comparables.reduce((t, d) => t + num(d.monto), 0) : null });
  const cifra = (v: number | null) => (v === null || !m ? 'Sin determinar' : monto(num(v), m));
  return (
    <>
      <section className="erp-cifras" aria-label="Deuda y pagos">
        <div className="erp-cifra"><span>Deuda reconocida</span><strong>{cifra(o.deuda)}</strong></div>
        <div className="erp-cifra"><span>Anticipos aplicados</span><strong>{m ? monto(num(o.anticipos), m) : '—'}</strong></div>
        <div className="erp-cifra"><span>Pagado</span><strong>{m ? monto(num(o.pagado), m) : '—'}</strong></div>
        <div className="erp-cifra"><span>Saldo por pagar</span><strong>{o.deuda === null ? '—' : cifra(o.saldo)}</strong></div>
      </section>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Documentos del proveedor</h2>{o.facturas_recepcion.length > 0 ? <span className="ayuda">Anotada en la compra: {o.facturas_recepcion.join(', ')}</span> : null}</div>
        {dif ? <p className="erp-aviso espera" style={{ margin: 12 }}>Los documentos suman {m && monto(Math.abs(dif), m)} {dif > 0 ? 'más' : 'menos'} que la deuda reconocida. La deuda no cambia sola: revise la compra o pida la corrección.</p> : null}
        {o.docs.length === 0 ? <p className="erp-vacio">Sin documentos registrados.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Documento</th><th className="num">Importe</th><th>Registró</th><th>Estado</th></tr></thead>
            <tbody>{o.docs.map((d) => (
              <tr key={d.id}><td>{fechaCorta(d.fecha)}</td><td>{TIPOS_DOC[d.tipo]} {d.numero}{d.autorizacion || d.nota ? <span className="erp-secundario">{[d.autorizacion && `Autorización ${d.autorizacion}`, d.nota].filter(Boolean).join(' · ')}</span> : null}</td>
                <td className="num">{monto(num(d.monto), d.moneda)}</td><td>{d.quien ?? '—'}</td>
                <td>{d.anulado_en ? <><Chip>Anulado</Chip><span className="erp-secundario">{d.motivo}</span></> : registra ? (
                  <form action={anularDocProveedor}><input type="hidden" name="id" value={d.id} /><input type="hidden" name="volver" value={volver} />
                    <Confirmar texto="Anular" peligro motivo titulo={`Anular ${TIPOS_DOC[d.tipo].toLowerCase()} ${d.numero}`} detalle="El documento queda a la vista como anulado. La deuda no cambia." confirmar="Anular documento" /></form>
                ) : <Chip tono="ok">Vigente</Chip>}</td></tr>
            ))}</tbody>
          </table></div>
        )}
        {registra && (
          <details className="erp-detalle" style={{ padding: 12 }}><summary>Registrar un documento recibido</summary>
            <form action={registrarDocProveedor} className="erp-formulario" style={{ marginTop: 12 }}>
              <input type="hidden" name="origen_tipo" value={o.tipo} /><input type="hidden" name="origen" value={o.id} /><input type="hidden" name="volver" value={volver} />
              <div className="erp-rejilla">
                <label className="erp-campo">Tipo<select name="tipo" defaultValue="factura">{Object.entries(TIPOS_DOC).map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
                <label className="erp-campo">Número<input name="numero" required maxLength={40} /></label>
                <CampoFecha nombre="fecha" etiqueta="Fecha" max={hoyLaPaz()} />
                <label className="erp-campo">Importe<input name="monto" required inputMode="decimal" /></label>
                <Segmentado nombre="moneda" etiqueta="Moneda" opciones={MONEDAS} valor={m ?? 'BOB'} />
                <label className="erp-campo ancho">Código de autorización (opcional)<input name="autorizacion" maxLength={100} pattern="[0-9A-Za-z\-]{6,}" title="Letras, números y guiones" /></label>
                <label className="erp-campo ancho">Nota (opcional)<input name="nota" maxLength={300} /></label>
              </div>
              <div><BotonEnviar texto="Registrar documento" className="boton" /></div>
            </form>
          </details>
        )}
      </section>
    </>
  );
}
