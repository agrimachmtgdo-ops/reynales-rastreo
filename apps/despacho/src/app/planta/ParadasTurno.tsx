'use client';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { terminarParada } from './acciones';
import { horaBolivia, tipoParadaTexto } from '@/lib/turnos';
import { duracionTexto, horaAhoraBolivia, type ParadaTurno } from '@/lib/oee';

const CLASE_TIPO: Record<string, string> = { planificada: 'pl-parada-plan', externa: 'pl-parada-ext', no_planificada: 'pl-parada-noplan' };

/** T2c: paradas del turno (diseño «Turnos T2c - paradas con hora y OEE»), con «Terminar parada» en la abierta. */
export default function ParadasTurno({ turnoId, paradas }: { turnoId: string; paradas: ParadaTurno[] }) {
  if (!paradas.length) return null;
  const total = paradas.reduce((s, p) => s + (p.minutos ?? (p.inicio ? Math.max(0, (Date.now() - Date.parse(p.inicio)) / 60_000) : 0)), 0);
  return (
    <section className="pl-paradas" aria-label="Paradas del turno">
      <div className="pl-paradas-cabeza"><h2 className="pl-paso">Paradas del turno</h2><strong>{duracionTexto(total)}</strong></div>
      <ul>
        {paradas.map((p) => {
          const abierta = !!p.inicio && !p.fin;
          return (
            <li key={p.id} className={abierta ? 'abierta' : undefined}>
              <em className={abierta ? 'pl-etiqueta-rojo' : `pl-parada-tipo ${CLASE_TIPO[p.tipo] ?? ''}`}>{abierta ? 'Abierta' : tipoParadaTexto(p.tipo)}</em>
              <span>
                <strong>{[p.motivo, p.equipo].filter(Boolean).join(' · ')}</strong>
                <small>{abierta
                  ? `${tipoParadaTexto(p.tipo)} · desde ${horaBolivia(p.inicio)} · ${duracionTexto((Date.now() - Date.parse(p.inicio!)) / 60_000)} hasta ahora`
                  : p.inicio ? `${horaBolivia(p.inicio)} – ${horaBolivia(p.fin)} · ${duracionTexto(p.minutos)}${p.tipo === 'planificada' ? ' · no resta disponibilidad' : ''}`
                  : `${duracionTexto(p.minutos)} (sin hora)`}</small>
              </span>
              {abierta && <Terminar turnoId={turnoId} id={p.id} />}
            </li>
          );
        })}
      </ul>
      <p className="ayuda">Las paradas planificadas no restan disponibilidad. Las externas sí restan, pero se muestran aparte para no culpar a la línea.</p>
    </section>
  );
}

function Terminar({ turnoId, id }: { turnoId: string; id: string }) {
  const router = useRouter();
  const [hora, setHora] = useState(horaAhoraBolivia);
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  return (
    <div className="pl-terminar-parada">
      <label><span className="solo-lector">Hora de fin</span>
        <input type="time" value={hora} onChange={(e) => { setHora(e.target.value); setError(null); }} />
      </label>
      <button type="button" className="boton secundario" disabled={pendiente}
        onClick={() => iniciar(async () => {
          try {
            const r = await terminarParada(turnoId, id, hora || null);
            if (!r.ok) return setError(r.mensaje);
            router.refresh();
          } catch { setError('No se pudo terminar. Vuelva a intentar.'); }
        })}>{pendiente ? 'Guardando…' : 'Terminar parada'}</button>
      {error && <div role="alert" className="mensaje-error">{error}</div>}
    </div>
  );
}
