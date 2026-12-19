import { duracion, horaLaPaz } from '@/lib/centroControl';
import type { Tramo } from '@/lib/maquina';

const NOMBRE: Record<Tramo['tipo'], string> = { marcha: 'En marcha', parada: 'Detenida', 'sin-senal': 'Sin señal del ESP32' };

/** Línea de tiempo de hoy (00:00 a 24:00 de La Paz): marcha, parada y sin señal, con el total de cada uno. */
export function LineaTiempo({ tramos, desdeMs, leidoMs, nombre }: { tramos: Tramo[]; desdeMs: number; leidoMs: number; nombre: string }) {
  const dia = 24 * 3600_000;
  const pct = (ms: number) => Math.min(100, Math.max(0, ((ms - desdeMs) / dia) * 100));
  const total = (tipo: Tramo['tipo']) => tramos.filter((t) => t.tipo === tipo).reduce((s, t) => s + (t.finMs - t.inicioMs) / 1000, 0);
  return (
    <section className="iot-p iot-ancho" aria-label={`Línea de tiempo de hoy · ${nombre}`}>
      <div className="iot-lb">Hoy, hora por hora · {nombre}</div>
      {tramos.length === 0 ? (
        <p className="iot-s">Todavía no hay datos de hoy.</p>
      ) : (
        <>
          <div className="iot-tiempo" role="img"
            aria-label={`En marcha ${duracion(total('marcha'))}, detenida ${duracion(total('parada'))}, sin señal ${duracion(total('sin-senal'))}`}>
            {tramos.map((t) => (
              <div key={t.inicioMs} className={`iot-tramo iot-tramo-${t.tipo}`}
                style={{ left: `${pct(t.inicioMs)}%`, width: `${Math.max(0.15, pct(t.finMs) - pct(t.inicioMs))}%` }}
                title={`${NOMBRE[t.tipo]} · ${horaLaPaz(new Date(t.inicioMs).toISOString()).slice(0, 5)}–${horaLaPaz(new Date(t.finMs).toISOString()).slice(0, 5)}`} />
            ))}
            <div className="iot-tiempo-ahora" style={{ left: `${pct(leidoMs)}%` }} />
          </div>
          <div className="iot-tiempo-horas" aria-hidden="true">
            {[0, 3, 6, 9, 12, 15, 18, 21, 24].map((h) => <span key={h} style={{ left: `${(h / 24) * 100}%` }}>{String(h).padStart(2, '0')}</span>)}
          </div>
          <p className="iot-s iot-tiempo-leyenda">
            <span><i className="iot-tramo-marcha" /> En marcha {duracion(total('marcha'))}</span>
            <span><i className="iot-tramo-parada" /> Detenida {duracion(total('parada'))}</span>
            <span><i className="iot-tramo-sin-senal" /> Sin señal {duracion(total('sin-senal'))}</span>
          </p>
        </>
      )}
    </section>
  );
}
