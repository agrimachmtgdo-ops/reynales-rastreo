import Link from 'next/link';
import type { TramoSinTurno } from '@/lib/cierreCaptura';

export interface TurnoResumen { id: string; nombre: string; horario: string | null; estado: 'abierto' | 'correccion' | 'cerrado' | 'aprobado'; kg: number; sacos: number }
const n = (x: number) => x.toLocaleString('es-BO', { maximumFractionDigits: 1 });
const ESTADO = { abierto: ['Abierto', 'oro'], correccion: ['En corrección', 'oro'], cerrado: ['Cerrado', ''], aprobado: ['Aprobado', 'gris'] } as const;

/** Lo envasado por turno y su total. Un tramo programado sin turno solo se avisa: nunca se crea ni cuenta en el total. */
export default function TurnosDia({ turnos, sinTurno, parada, estadoCierre }: { turnos: TurnoResumen[]; sinTurno: TramoSinTurno[]; parada: string | null; estadoCierre: string }) {
  const porVerificar = turnos.filter((t) => t.estado === 'abierto' || t.estado === 'correccion').length + sinTurno.length;
  return (
    <section className="cd-tarjeta">
      <h2>1. Turnos del día</h2>
      <dl className="cd-cifras">
        <div><dt>Turnos registrados</dt><dd>{turnos.length}</dd></div>
        <div className={porVerificar ? 'atencion' : undefined}><dt>Por verificar</dt><dd>{porVerificar}</dd></div>
        <div><dt>Total de sacos</dt><dd>{n(turnos.reduce((s, t) => s + t.sacos, 0))}</dd></div>
        <div><dt>Total envasado</dt><dd>{n(turnos.reduce((s, t) => s + t.kg, 0))} kg</dd></div>
        <div><dt>Cierre</dt><dd>{estadoCierre}</dd></div>
      </dl>
      {turnos.length === 0 ? <p className="ayuda">No hay turnos registrados en este día.</p> : (
        <table className="cd-tabla cd-turnos">
          <thead><tr><th>Turno</th><th className="num">Sacos</th><th className="num">Kilogramos</th><th>Estado</th></tr></thead>
          <tbody>{turnos.map((t) => (
            <tr key={t.id}>
              <td><Link href={`/produccion/turnos/${t.id}`}><strong>{t.nombre}</strong></Link>{t.horario && <small>{t.horario}</small>}</td>
              <td className="num">{n(t.sacos)}</td><td className="num">{n(t.kg)} kg</td>
              <td><span className={`rp-pildora ${ESTADO[t.estado][1]}`}>{ESTADO[t.estado][0]}</span></td>
            </tr>
          ))}</tbody>
        </table>
      )}
      {sinTurno.length > 0 && turnos.length > 0 && (
        <p className="mensaje-aviso" role="status">
          {sinTurno.map((x) => (x.nombre ? `Turno ${x.nombre} (${x.desde} a ${x.hasta})` : `De ${x.desde} a ${x.hasta}`)).join(' y ')}: está en el horario de la línea y no tiene registro.
          {parada ? ` El día figura como parada de planta («${parada}»).` : ''} Verifique si se trabajó antes de cerrar; si no hubo turno, siga con el cierre.
        </p>
      )}
    </section>
  );
}
