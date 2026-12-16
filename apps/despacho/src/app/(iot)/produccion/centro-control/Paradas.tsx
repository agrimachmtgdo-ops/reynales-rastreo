import { duracionParada, duracionParadaS, estadoTurnoParada, horaLaPaz, resumenParadas, type ParadaIot } from '@/lib/centroControl';
import MotivoParada from './MotivoParada';
import { Tag } from './Piezas';

/** Texto corto del resumen: «2 paradas · 4 min 55 s». */
export function textoResumen(paradas: ParadaIot[], equipoId: string, leidoMs: number): string {
  const r = resumenParadas(paradas, equipoId, leidoMs);
  if (r.cantidad === 0) return 'Sin paradas';
  return `${r.cantidad} ${r.cantidad === 1 ? 'parada' : 'paradas'} · ${duracionParada(r.segundos)}`;
}

/**
 * Paradas de hoy de 1 minuto o más que marcó el ESP32: hora de inicio y fin, duración, motivo y si ya está en el turno.
 * Quien opera la planta (jefe de turno) elige el motivo aquí; el resto la ve.
 */
export function ListaParadas({ paradas, motivos, puedeAsignar, nombres, leidoMs, titulo = 'Paradas de hoy', error = null }: {
  paradas: ParadaIot[];
  motivos: { id: string; nombre: string }[];
  puedeAsignar: boolean;
  /** equipo_id → «Extrusora 1». Con más de un equipo, la tabla muestra la columna Extrusora. */
  nombres: Record<string, string>;
  leidoMs: number;
  titulo?: string;
  error?: string | null;
}) {
  const equipos = Object.keys(nombres);
  const varios = equipos.length > 1;
  const sinMotivo = paradas.filter((p) => !p.motivo_id).length;
  return (
    <section className="iot-p iot-ancho" id="paradas" aria-label={titulo}>
      <div className="iot-lb">{titulo} · 1 minuto o más<Tag e="E1" /></div>
      <p className="iot-s">
        {equipos.map((id) => `${nombres[id]}: ${textoResumen(paradas, id, leidoMs).toLowerCase()}`).join(' · ')}
        {sinMotivo > 0 && <> · <b>{sinMotivo} sin motivo</b></>}
      </p>
      {error ? (
        <p className="iot-s iot-texto-error">No se pudieron leer las paradas: {error}</p>
      ) : paradas.length === 0 ? (
        <p className="iot-s">Hoy no hubo paradas de 1 minuto o más.</p>
      ) : (
        <div className="iot-tabla-envoltura">
          <table className="iot-tabla">
            <thead>
              <tr>
                {varios && <th scope="col">Extrusora</th>}
                <th scope="col">Inicio</th>
                <th scope="col">Fin</th>
                <th scope="col" className="iot-der">Duración</th>
                <th scope="col">Motivo</th>
                <th scope="col">Turno</th>
              </tr>
            </thead>
            <tbody>
              {paradas.map((p) => {
                const t = estadoTurnoParada(p);
                const editable = puedeAsignar && t.clave !== 'en-turno';
                return (
                  <tr key={p.id}>
                    {varios && <th scope="row">{nombres[p.equipo_id] ?? 'Equipo'}</th>}
                    <td className="iot-n">{horaLaPaz(p.inicio)}</td>
                    <td className="iot-n">{p.fin ? horaLaPaz(p.fin) : <b>sigue parada</b>}</td>
                    <td className="iot-n iot-der">
                      {duracionParada(duracionParadaS(p, leidoMs))}
                      {p.con_falla && <div className="iot-s">▲ con falla de motor</div>}
                    </td>
                    <td>
                      {editable
                        ? <MotivoParada paradaId={p.id} motivoId={p.motivo_id} nota={p.nota} motivos={motivos} />
                        : <>{p.motivo ?? <span className="iot-turno-sin-motivo">Motivo por asignar</span>}{p.nota && <div className="iot-s">{p.nota}</div>}</>}
                    </td>
                    <td><span className={`iot-turno-${t.clave}`}>{t.texto}</span></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
      <p className="iot-s">
        Con el motivo puesto y la extrusora otra vez en marcha, la parada pasa sola al turno abierto de su línea. Si ya hay una
        parada anotada a mano a esa hora, no se duplica. Ya en el turno, el motivo se cambia anulando ese registro en el turno.
      </p>
    </section>
  );
}
