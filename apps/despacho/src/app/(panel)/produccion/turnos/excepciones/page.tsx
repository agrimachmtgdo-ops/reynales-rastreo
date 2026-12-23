import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraLaPaz } from '@/lib/centroControl';
import { ESTADO_TURNO } from '@/lib/turnos';
import type { TurnoExcepcional } from '@/lib/excepcionTurno';
import '../revision.css';

export const dynamic = 'force-dynamic';

/** Turnos históricos sin horas identificados por Gerencia y todas las excepciones aplicadas o revertidas. */
export default async function PaginaExcepciones() {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('turnos_excepcionales');
  const lista = (data ?? []) as TurnoExcepcional[];
  return (
    <>
      <AvisoLectura />
      <section className="rp-pagina">
        <div className="rp-cabecera">
          <p className="rp-migas"><Link href="/produccion">Producción</Link> › <Link href="/produccion/turnos">Turnos</Link> › <span>Aprobación excepcional</span></p>
          <h1>Aprobación excepcional de turnos históricos</h1>
          <p className="rp-bajada">Turnos en los que no existe un registro de las horas de las extrusoras. Cada uno se revisa y se aprueba por separado; la lista es cerrada y no admite otros turnos.</p>
        </div>
        {error && <div className="mensaje-error">{mensajeError(error, 'No se pudo leer la lista.')}</div>}
        {!error && lista.length === 0 && <p className="vacio-catalogo">No hay turnos identificados.</p>}
        {lista.length > 0 && (
          <div className="rv-tabla-envoltura"><table className="rv-tabla">
            <thead><tr><th>Turno</th><th className="num">Producción</th><th>Sin registro histórico</th><th>Estado</th><th>Excepción</th></tr></thead>
            <tbody>{lista.map((t) => (
              <tr key={t.turno_id}>
                <td><Link href={`/produccion/turnos/${t.turno_id}#excepcion`}>{t.fecha.split('-').reverse().join('/')} · {t.turno ?? '—'}</Link><small>{t.linea}</small></td>
                <td className="num">{Math.round(Number(t.produccion_kg)).toLocaleString('es-BO')} kg</td>
                <td>{t.equipos ?? '—'}</td>
                <td>{ESTADO_TURNO[t.estado_turno as keyof typeof ESTADO_TURNO]?.texto ?? t.estado_turno}</td>
                <td>{t.excepciones.length === 0 ? 'Sin solicitar' : t.excepciones.map((x) => (
                  <div key={x.id}>{x.estado === 'aprobada' ? 'Aprobada' : 'Revertida'} por {x.autorizado_por} el {fechaHoraLaPaz(Date.parse(x.autorizado_en))}<small>«{x.motivo}»{x.revertido_en ? ` · revertida el ${fechaHoraLaPaz(Date.parse(x.revertido_en))}` : ''}</small></div>
                ))}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
