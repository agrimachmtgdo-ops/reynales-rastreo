'use client';
import { useEffect, useState } from 'react';
import { cuentaEnVivo, horaLaPaz, horas, reloj, valor, vistaEstado, type FilaCentro } from '@/lib/centroControl';

/** Lo que el servidor calculó al leer la base: segundos en el estado actual y de marcha hoy, en ese instante. */
export type FilaEnVivo = FilaCentro & { enEstadoS: number | null; marchaHoyS: number | null };

/**
 * Tarjetas del Centro de control con reloj en vivo: «Operando hace» y «Horas de marcha hoy» avanzan segundo a segundo
 * desde la última lectura de la base y se corrigen con cada envío del ESP32 (la página se relee al llegar uno).
 * Si pasan más de 45 s sin envío, el conteo se detiene y la tarjeta muestra «Sin conexión».
 */
export default function TarjetasExtrusoras({ filas, leidoMs }: { filas: FilaEnVivo[]; leidoMs: number }) {
  const [transcurrido, setTranscurrido] = useState(0);
  useEffect(() => {
    const inicio = Date.now();
    setTranscurrido(0);
    const id = setInterval(() => setTranscurrido((Date.now() - inicio) / 1000), 1000);
    return () => clearInterval(id);
  }, [leidoMs]);

  return (
    <div className="cc-rejilla">
      {filas.map((f) => {
        const edad = f.edad_s ?? Infinity;
        const enEstado = f.enEstadoS == null ? null : cuentaEnVivo(f.enEstadoS, edad, transcurrido);
        const v = vistaEstado({ state: f.state, edad_s: f.edad_s == null ? null : f.edad_s + transcurrido });
        const conectado = v.clave !== 'sin-senal' && v.clave !== 'sin-datos';
        const hoy = f.marchaHoyS == null ? null
          : v.clave === 'operando' || (v.clave === 'sin-senal' && f.state === 'RUNNING') ? cuentaEnVivo(f.marchaHoyS, edad, transcurrido).segundos
          : f.marchaHoyS;
        const edadAhora = f.edad_s == null ? null : Math.round(f.edad_s + transcurrido);
        return (
          <article key={f.equipo_id} className={`rp-tarjeta cc-tarjeta cc-${v.clave}`}>
            <header className="cc-cabeza">
              <div>
                <h2>{f.nombre}</h2>
                <p className="cc-sub">{f.dispositivo}{f.potencia_kw ? ` · motor ${valor(f.potencia_kw, 'kW')}` : ''}</p>
              </div>
              <span className={`cc-estado cc-estado-${v.clave}`} role="status">{v.texto}</span>
            </header>
            <p className="cc-desde">
              {conectado && enEstado ? <>{v.texto} hace <strong className="cc-reloj">{reloj(enEstado.segundos)}</strong></>
                : v.clave === 'sin-senal' ? <>Último envío hace {edadAhora != null ? reloj(edadAhora) : '—'}</>
                : 'Esperando la primera lectura del ESP32'}
            </p>
            <dl className="cc-datos">
              <div><dt>Horas de marcha hoy</dt><dd>{f.marchaHoyS == null ? horas(f.horas_hoy) : reloj(hoy)}</dd></div>
              <div><dt>Horómetro</dt><dd>{horas(f.horas_total)}</dd></div>
              <div><dt>Corriente</dt><dd>{valor(f.corriente_a, 'A')}</dd></div>
              <div><dt>Potencia</dt><dd>{valor(f.potencia_actual_kw, 'kW', 1)}</dd></div>
              <div><dt>Temperatura</dt><dd>{valor(f.temperatura_c, '°C')}</dd></div>
              <div><dt>Variador alimentador</dt><dd>{valor(f.variador_hz, 'Hz', 1)}</dd></div>
            </dl>
            <p className="cc-pie">Última lectura {horaLaPaz(f.captured_at)} · firmware {f.firmware ?? '—'}{f.corriente_a == null && f.temperatura_c == null ? ' · corriente, potencia y variador llegan en E2; temperatura en E3' : ''}</p>
          </article>
        );
      })}
    </div>
  );
}
