'use client';
import { useState, useTransition } from 'react';
import { NOMBRE_NIVEL, type NivelAlarma } from '@/lib/alarmas';
import { guardarRegla, guardarHoraResumen, guardarMetaATiempo, guardarSilencio, type ResultadoRegla } from './acciones';

export interface Regla {
  tipo: string;
  nombre: string;
  nivel: NivelAlarma;
  area: string;
  plazo_min: number | null;
  activa: boolean;
}

/** Una fila de la tabla de reglas: nivel, plazo para escalar y encendido. */
export function FilaRegla({ regla: r, area, edita }: { regla: Regla; area: string; edita: boolean }) {
  const [nivel, setNivel] = useState<NivelAlarma>(r.nivel);
  const [plazo, setPlazo] = useState(r.plazo_min == null ? '' : String(r.plazo_min));
  const [activa, setActiva] = useState(r.activa);
  const [pendiente, iniciar] = useTransition();
  const [resultado, setResultado] = useState<ResultadoRegla | null>(null);
  const cambio = nivel !== r.nivel || plazo !== (r.plazo_min == null ? '' : String(r.plazo_min)) || activa !== r.activa;
  const usaPlazo = nivel === 'resumen' || r.tipo === 'whatsapp_escalada';

  return (
    <tr className={activa ? undefined : 'alr-regla-apagada'}>
      <th scope="row">
        {r.nombre}
        {resultado && <span className={resultado.ok ? 'alr-ok' : 'alr-error'} role="status">{resultado.mensaje}</span>}
      </th>
      <td>{area}</td>
      <td>
        <select value={nivel} disabled={!edita || pendiente} onChange={(e) => setNivel(e.target.value as NivelAlarma)} aria-label={`Nivel de ${r.nombre}`}>
          {(Object.keys(NOMBRE_NIVEL) as NivelAlarma[]).map((n) => <option key={n} value={n}>{NOMBRE_NIVEL[n]}</option>)}
        </select>
      </td>
      <td>
        {usaPlazo ? (
          <span className="alr-regla-plazo">
            <input type="number" inputMode="numeric" min={5} max={10080} step={5} value={plazo} placeholder="no escala"
              disabled={!edita || pendiente} onChange={(e) => setPlazo(e.target.value)} aria-label={`Plazo de ${r.nombre} en minutos laborales`} />
            <span>min</span>
          </span>
        ) : <span className="alr-ayuda">—</span>}
      </td>
      <td>
        <label className="alr-regla-activa">
          <input type="checkbox" checked={activa} disabled={!edita || pendiente} onChange={(e) => setActiva(e.target.checked)} />
          <span>{activa ? 'Encendida' : 'Apagada'}</span>
        </label>
      </td>
      <td>
        {edita && (
          <button type="button" className="boton secundario" disabled={!cambio || pendiente}
            onClick={() => iniciar(async () => setResultado(await guardarRegla(r.tipo, nivel, plazo, activa)))}>
            Guardar
          </button>
        )}
      </td>
    </tr>
  );
}

/** Hora del resumen diario. */
export function HoraResumen({ hora, edita }: { hora: string; edita: boolean }) {
  const [valor, setValor] = useState(hora);
  const [pendiente, iniciar] = useTransition();
  const [resultado, setResultado] = useState<ResultadoRegla | null>(null);
  return (
    <div className="alr-hora-resumen">
      <label>
        <span>Hora del resumen diario</span>
        <input type="time" value={valor} disabled={!edita || pendiente} onChange={(e) => setValor(e.target.value)} />
      </label>
      {edita && (
        <button type="button" className="boton secundario" disabled={pendiente || valor === hora || !valor}
          onClick={() => iniciar(async () => setResultado(await guardarHoraResumen(valor)))}>
          Guardar hora
        </button>
      )}
      {resultado && <span className={resultado.ok ? 'alr-ok' : 'alr-error'} role="status">{resultado.mensaje}</span>}
    </div>
  );
}

/** E3: horario de silencio (solo urgentes) y meta del reporte «Tiempo de respuesta». */
export function SilencioYMeta({ desde, hasta, meta, edita }: { desde: string; hasta: string; meta: number; edita: boolean }) {
  const [d, setD] = useState(desde);
  const [h, setH] = useState(hasta);
  const [m, setM] = useState(String(meta));
  const [pendiente, iniciar] = useTransition();
  const [resultado, setResultado] = useState<ResultadoRegla | null>(null);
  return (
    <div className="alr-hora-resumen alr-silencio">
      <label>
        <span>Silencio desde</span>
        <input type="time" value={d} disabled={!edita || pendiente} onChange={(e) => setD(e.target.value)} />
      </label>
      <label>
        <span>hasta</span>
        <input type="time" value={h} disabled={!edita || pendiente} onChange={(e) => setH(e.target.value)} />
      </label>
      {edita && (
        <button type="button" className="boton secundario" disabled={pendiente || (d === desde && h === hasta) || !d || !h}
          onClick={() => iniciar(async () => setResultado(await guardarSilencio(d, h)))}>
          Guardar silencio
        </button>
      )}
      <label>
        <span>Meta «resueltas a tiempo» (%)</span>
        <input type="number" min={50} max={100} step={1} value={m} disabled={!edita || pendiente} onChange={(e) => setM(e.target.value)} />
      </label>
      {edita && (
        <button type="button" className="boton secundario" disabled={pendiente || m === String(meta) || !m}
          onClick={() => iniciar(async () => setResultado(await guardarMetaATiempo(Number(m))))}>
          Guardar meta
        </button>
      )}
      {resultado && <span className={resultado.ok ? 'alr-ok' : 'alr-error'} role="status">{resultado.mensaje}</span>}
    </div>
  );
}
