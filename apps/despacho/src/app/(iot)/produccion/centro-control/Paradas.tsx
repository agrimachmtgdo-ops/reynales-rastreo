import {
  duracionCorteS, duracionParada, horaLaPaz, resumenParadas, variacionTexto,
  type CorteSenal, type FilaComparacion, type ParadaIot, type TotalTurno,
} from '@/lib/centroControl';
import { Tag } from './Piezas';

/** Texto corto del resumen: «2 paradas · 4 min 55 s». */
export function textoResumen(paradas: ParadaIot[], equipoId: string, leidoMs: number): string {
  const r = resumenParadas(paradas, equipoId, leidoMs);
  if (r.cantidad === 0) return 'Sin paradas';
  return `${r.cantidad} ${r.cantidad === 1 ? 'parada' : 'paradas'} · ${duracionParada(r.segundos)}`;
}

const tiempo = (s: number | null) => (s == null ? '—' : duracionParada(s));

/**
 * Paradas de hoy: el tiempo real que marcó el ESP32, el que reportó el jefe de turno en el módulo Turno (con su motivo)
 * y la variación. Aquí no se registra nada: la parada y su motivo los anota el jefe en el módulo Turno.
 */
export function ListaParadas({ filas, totales, nombres, titulo = 'Paradas de hoy', error = null, cortes = [], leidoMs = 0 }: {
  filas: FilaComparacion[];
  totales: TotalTurno[];
  /** Tramos sin datos del ESP32 (2 min o más): van en la lista pero no son paradas ni entran en los totales. */
  cortes?: CorteSenal[];
  /** Hora de la lectura, para el corte que sigue abierto. */
  leidoMs?: number;
  /** equipo_id → «Extrusora 1». */
  nombres: Record<string, string>;
  titulo?: string;
  error?: string | null;
}) {
  const conExtrusora = Object.keys(nombres).length > 1 || filas.some((f) => f.equipo_id == null);
  const noReportadas = filas.filter((f) => f.estado.clave === 'no-reportada').length;
  const noMarcadas = filas.filter((f) => f.estado.clave === 'no-marcada').length;
  // Inicio del día de La Paz (UTC−4) de la lectura: un corte que viene de ayer muestra «ayer» delante de la hora.
  const inicioDia = Math.floor((leidoMs - 4 * 3_600_000) / 86_400_000) * 86_400_000 + 4 * 3_600_000;
  const renglones = [
    ...filas.map((f) => ({ tipo: 'parada' as const, f, t: f.inicio ? Date.parse(f.inicio) : -Infinity })),
    ...cortes.map((c) => ({ tipo: 'corte' as const, c, t: Date.parse(c.inicio) })),
  ].sort((a, b) => b.t - a.t);
  return (
    <section className="iot-p iot-ancho" id="paradas" aria-label={titulo}>
      <div className="iot-lb">{titulo} · ESP32 contra el turno<Tag e="E1" /></div>
      {(noReportadas > 0 || noMarcadas > 0 || cortes.length > 0) && (
        <p className="iot-s">
          {[
            noReportadas > 0 && <b key="nr">{noReportadas} {noReportadas === 1 ? 'parada no reportada' : 'paradas no reportadas'} en el turno</b>,
            noMarcadas > 0 && <b key="nm">{noMarcadas} anotada{noMarcadas === 1 ? '' : 's'} en el turno que el ESP32 no marcó</b>,
            cortes.length > 0 && <b key="cs">{cortes.length} {cortes.length === 1 ? 'tramo' : 'tramos'} sin señal del ESP32</b>,
          ].filter(Boolean).flatMap((x, i) => (i ? [' · ', x] : [x]))}
        </p>
      )}
      {error ? (
        <p className="iot-s iot-texto-error">No se pudieron leer las paradas: {error}</p>
      ) : renglones.length === 0 ? (
        <p className="iot-s">Hoy no hubo paradas de 1 minuto o más, ni paradas anotadas en el turno.</p>
      ) : (
        <div className="iot-tabla-envoltura">
          <table className="iot-tabla">
            <thead>
              <tr>
                {conExtrusora && <th scope="col">Extrusora</th>}
                <th scope="col">Inicio</th>
                <th scope="col">Fin</th>
                <th scope="col" className="iot-der">Tiempo ESP32</th>
                <th scope="col" className="iot-der">Tiempo reportado</th>
                <th scope="col" className="iot-der">Variación</th>
                <th scope="col">Estado</th>
              </tr>
            </thead>
            <tbody>
              {renglones.map((r) => r.tipo === 'corte' ? (
                <tr key={`corte-${r.c.equipo_id}-${r.c.inicio}`} className="iot-fila-sin-senal">
                  {conExtrusora && <th scope="row">{nombres[r.c.equipo_id] ?? 'Extrusora'}</th>}
                  <td className="iot-n">{Date.parse(r.c.inicio) < inicioDia ? 'ayer ' : ''}{horaLaPaz(r.c.inicio)}</td>
                  <td className="iot-n">{r.c.fin ? horaLaPaz(r.c.fin) : <b>sigue sin señal</b>}</td>
                  <td className="iot-n iot-der">{duracionParada(duracionCorteS(r.c, leidoMs))}</td>
                  <td className="iot-n iot-der">—</td>
                  <td className="iot-n iot-der">—</td>
                  <td>
                    <span className="iot-parada-sin-senal">Sin señal del ESP32{r.c.reinicio ? ' · reinicio del ESP32' : ''}</span>
                  </td>
                </tr>
              ) : ((f) => (
                <tr key={f.clave}>
                  {conExtrusora && <th scope="row">{f.equipo_id ? (nombres[f.equipo_id] ?? 'Extrusora') : 'Línea, sin extrusora'}</th>}
                  <td className="iot-n">{f.inicio ? horaLaPaz(f.inicio) : '—'}</td>
                  <td className="iot-n">{f.fin ? horaLaPaz(f.fin) : f.inicio ? <b>sigue parada</b> : '—'}</td>
                  <td className="iot-n iot-der">
                    {tiempo(f.esp32S)}
                    {f.con_falla && <div className="iot-s">▲ con falla de motor</div>}
                  </td>
                  <td className="iot-der">
                    <span className="iot-n">{tiempo(f.reportadoS)}</span>
                    {f.motivos.length > 0 && <div className="iot-s">{f.motivos.join(' · ')}</div>}
                  </td>
                  <td className={`iot-n iot-der ${f.resaltar ? 'iot-variacion-alta' : ''}`}>
                    {f.variacionS == null ? '—' : variacionTexto(f.variacionS)}
                  </td>
                  <td><span className={`iot-parada-${f.estado.clave}`}>{f.estado.texto}</span></td>
                </tr>
              ))(r.f))}
            </tbody>
          </table>
        </div>
      )}
      {!error && totales.length > 0 && (
        <div className="iot-tabla-envoltura">
          <table className="iot-tabla iot-totales-paradas">
            <caption className="iot-lb">Totales por turno</caption>
            <thead>
              <tr>
                <th scope="col">Turno</th>
                <th scope="col" className="iot-der">Tiempo ESP32</th>
                <th scope="col" className="iot-der">Tiempo reportado</th>
                <th scope="col" className="iot-der">Variación</th>
              </tr>
            </thead>
            <tbody>
              {totales.map((t) => (
                <tr key={t.turno_id ?? `fuera-${t.linea_id}`}>
                  <th scope="row">{t.nombre}</th>
                  <td className="iot-n iot-der">{duracionParada(t.esp32S)}</td>
                  <td className="iot-n iot-der">{duracionParada(t.reportadoS)}</td>
                  <td className={`iot-n iot-der ${Math.abs(t.variacionS) >= 300 ? 'iot-variacion-alta' : ''}`}>{variacionTexto(t.variacionS)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <p className="iot-s">
        El jefe de turno anota las paradas y su motivo en el módulo Turno; aquí solo se comparan con lo que marcó el ESP32.
        Variación = tiempo reportado − tiempo del ESP32, en ámbar desde 5 min. Las paradas de menos de 10 min no se anotan en
        el turno, por eso no cuentan en la variación, igual que la que sigue en curso.
        {cortes.length > 0 && <> «Sin señal del ESP32»: 2 min o más sin datos; no se sabe si la extrusora paró, por eso no
          cuenta como parada ni en los totales. «Reinicio del ESP32»: el horómetro volvió atrás (por ejemplo, un corte de energía).</>}
      </p>
    </section>
  );
}
