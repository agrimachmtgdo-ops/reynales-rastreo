import Link from 'next/link';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { num } from '@/lib/erp';
import { explicacionRechazo, resultadoRechazo, type RechazoCobro as Rechazo } from '@/lib/cobroRechazado';
import CampoFecha from '../CampoFecha';
import Confirmar from '../Confirmar';
import { rechazarCobro } from '../acciones';

/** Decisión 7 · Rechazar un cobro confirmado (también de un mes cerrado) y ver qué quedó hecho. La base decide quién puede y con qué fecha. */
export default function RechazoCobro({ id, documento, r }: { id: string; documento: string; r: Rechazo }) {
  const rechazado = r.estado === 'rechazado';
  if (!rechazado && !r.puede) return null;
  return (
    <section className="erp-tarjeta" aria-label="Rechazo del cobro">
      <h2>{rechazado ? 'Cobro rechazado' : 'Si el banco rechaza este cobro'}</h2>
      <p>{rechazado ? resultadoRechazo(r) : explicacionRechazo(r)}</p>
      {!rechazado && r.conciliado ? <p className="ayuda">El ingreso ya está conciliado y su conciliación no cambia. La salida se marca en la conciliación del mes en que ocurre.</p> : null}
      <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
        <tbody>
          {rechazado ? <>
            <tr><th scope="row" style={{ whiteSpace: 'normal' }}>Motivo</th><td>{r.motivo ?? '—'}</td></tr>
            <tr><th scope="row" style={{ whiteSpace: 'normal' }}>Lo rechazó</th><td>{r.rechazado_por ?? '—'}{r.rechazado_en ? ` · ${fechaHoraBo(r.rechazado_en)}` : ''}</td></tr>
            {r.referencia ? <tr><th scope="row" style={{ whiteSpace: 'normal' }}>Referencia del banco</th><td>{r.referencia}</td></tr> : null}
          </> : null}
          <tr><th scope="row" style={{ whiteSpace: 'normal' }}>{rechazado ? 'Salió de' : 'Sale de'}</th><td>{rechazado && !r.fecha_efectiva ? 'Sin movimiento' : `${r.cuenta ?? 'Sin cuenta'} · ${monto(num(r.recibido), r.moneda)}`}</td></tr>
          <tr><th scope="row" style={{ whiteSpace: 'normal' }}>{rechazado ? 'Facturas que volvieron a deberse' : 'Facturas que vuelven a deberse'}</th>
            <td>{r.facturas.length === 0 ? 'Ninguna: el cobro no estaba aplicado' : r.facturas.map((f) => (
              <span key={f.id} style={{ display: 'block' }}><Link href={`/erp/documento?tipo=factura&id=${f.id}`}>{f.numero}</Link> · {monto(num(f.monto), r.moneda)}</span>
            ))}</td></tr>
        </tbody>
      </table></div>
      {rechazado ? null : (
        <form action={rechazarCobro} style={{ marginTop: 10 }}>
          <input type="hidden" name="id" value={id} />
          <input type="hidden" name="volver" value={`/erp/documento?tipo=cobro&id=${id}`} />
          <Confirmar texto="Rechazar cobro" titulo={`Rechazar el cobro ${documento}`} detalle={explicacionRechazo(r)} confirmar="Rechazar cobro" peligro motivo>
            <CampoFecha nombre="fecha" etiqueta="Fecha en que el banco lo rechazó" valor={r.hoy} min={r.desde} max={r.hoy} />
            <span className="ayuda">Desde el {fechaCorta(r.desde)} hasta hoy.</span>
            <label className="erp-campo">Referencia del banco <span className="erp-obligatorio">opcional</span><input name="referencia" maxLength={80} /></label>
          </Confirmar>
        </form>
      )}
    </section>
  );
}
