'use client';
import { useEffect, useState } from 'react';
import { consignaSimulada, SIM_HZ_MAX, SIM_HZ_MIN } from '@/lib/maquina';

const MODOS = [
  { clave: 'local', nombre: 'Local', activo: true },
  { clave: 'supervision', nombre: 'Supervisión', activo: true },
  { clave: 'remoto', nombre: 'Remoto manual', activo: false },
  { clave: 'semiauto', nombre: 'Semiautomático', activo: false },
  { clave: 'auto', nombre: 'Automático', activo: false },
] as const;

/**
 * Panel del variador del alimentador (aprobado 19-dic-2026) SOLO EN SIMULACIÓN: no envía órdenes al variador, no guarda
 * nada en la base y no arranca nada. La frecuencia real llega con E2 (lectura Modbus, solo lectura). Los modos remoto,
 * semiautomático y automático quedan deshabilitados hasta una integración autorizada con enclavamientos y permisos locales.
 */
export function VariadorSimulado({ conectado, hzReal }: { conectado: boolean; hzReal: number | null }) {
  const [modo, setModo] = useState<string>('supervision');
  const [solicitada, setSolicitada] = useState(30);
  const [aceptada, setAceptada] = useState<number | null>(null);
  const [actual, setActual] = useState<number | null>(null);
  const [aviso, setAviso] = useState('');

  // La frecuencia actual simulada sube o baja 1 Hz por segundo hacia la aceptada.
  useEffect(() => {
    if (aceptada == null) return;
    const t = setInterval(() => {
      setActual((a) => {
        const v = a ?? 0;
        if (Math.abs(aceptada - v) < 1) return aceptada;
        return Math.round((v + Math.sign(aceptada - v)) * 10) / 10;
      });
    }, 1000);
    return () => clearInterval(t);
  }, [aceptada]);

  const editable = modo === 'supervision';
  const fijar = (v: number) => setSolicitada(consignaSimulada(v));
  const solicitar = () => {
    if (!conectado) { setAviso('Bloqueado: el ESP32 no envía datos vigentes. Sin datos al día no se aceptan solicitudes.'); return; }
    setAceptada(solicitada);
    setAviso(`Solicitud simulada aceptada: ${solicitada.toLocaleString('es-BO')} Hz. No se envió nada al variador.`);
  };
  const hz = (v: number | null) => (v == null ? '—' : `${v.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} Hz`);

  return (
    <section className="iot-p iot-variador" aria-label="Variador del alimentador, simulación">
      <div className="iot-entre">
        <div className="iot-lb">Variador del alimentador</div>
        <span className="iot-dato-estado iot-dato-simulado">Simulación · no envía órdenes al variador</span>
      </div>
      <dl className="iot-variador-datos">
        <div><dt>Frecuencia real</dt><dd className="iot-n">{hzReal == null ? '— llega con E2' : hz(hzReal)}</dd></div>
        <div><dt>Actual (simulada)</dt><dd className="iot-n iot-valor-simulado">{hz(actual)}</dd></div>
        <div><dt>Solicitada</dt><dd className="iot-n iot-valor-simulado">{hz(solicitada)}</dd></div>
        <div><dt>Aceptada (simulada)</dt><dd className="iot-n iot-valor-simulado">{hz(aceptada)}</dd></div>
        <div><dt>Estado · comunicación</dt><dd>{conectado ? 'ESP32 en línea' : 'Sin datos vigentes'} · variador sin enlace (E2)</dd></div>
        <div><dt>Código de falla</dt><dd>— llega con E2</dd></div>
      </dl>
      <div className="iot-variador-modos" role="radiogroup" aria-label="Modo de operación">
        {MODOS.map((m) => (
          <button key={m.clave} type="button" role="radio" aria-checked={modo === m.clave} disabled={!m.activo}
            className={modo === m.clave ? 'on' : ''} onClick={() => setModo(m.clave)}
            title={m.activo ? undefined : 'Requiere integración autorizada con enclavamientos'}>
            {m.nombre}
          </button>
        ))}
      </div>
      {modo === 'local' ? (
        <p className="iot-s">Modo local: la frecuencia se ajusta en el tablero. Aquí solo se supervisa.</p>
      ) : (
        <div className="iot-variador-control">
          <button type="button" onClick={() => fijar(solicitada - 0.5)} disabled={!editable} aria-label="Bajar 0,5 Hz">−</button>
          <input type="number" inputMode="decimal" step={0.1} min={SIM_HZ_MIN} max={SIM_HZ_MAX} value={solicitada}
            onChange={(e) => { if (e.target.value !== '') fijar(Number(e.target.value)); }} disabled={!editable} aria-label="Consigna en Hz" />
          <button type="button" onClick={() => fijar(solicitada + 0.5)} disabled={!editable} aria-label="Subir 0,5 Hz">+</button>
          <input type="range" min={SIM_HZ_MIN} max={SIM_HZ_MAX} step={0.1} value={solicitada}
            onChange={(e) => fijar(Number(e.target.value))} disabled={!editable} aria-label="Consigna" />
          <button type="button" className="iot-boton" onClick={solicitar} disabled={!editable}>Solicitar ajuste</button>
        </div>
      )}
      {aviso && <p className="iot-s" role="status">{aviso}</p>}
      <p className="iot-s">
        Rango de prueba {SIM_HZ_MIN}–{SIM_HZ_MAX} Hz, no es el del variador. Remoto manual, Semiautomático y Automático quedan
        deshabilitados hasta una integración autorizada con enclavamientos y permisos locales. Sin arranque remoto.
      </p>
    </section>
  );
}
