'use client';
import { useRouter } from 'next/navigation';
import { useState, useTransition } from 'react';
import { terminarParada } from '@/app/planta/acciones';
import type { ParadaIncompleta } from '@/lib/previaCorreccion';
import { horaBolivia } from '@/lib/turnos';

/** Paradas sin su inicio o su fin. Hasta completarlas, el tiempo posible es provisional; el sistema no supone la hora. */
export default function ParadasIncompletas({ turnoId, paradas, edita }: { turnoId: string; paradas: ParadaIncompleta[]; edita: boolean }) {
  if (!paradas.length) return null;
  return (
    <div className="hs-incompletas" role="group" aria-label="Paradas incompletas">
      <p className="rv-alerta-linea ambar"><strong>{paradas.length === 1 ? 'A una parada le falta su hora.' : `A ${paradas.length} paradas les falta su hora.`}</strong> Hasta completarla, el tiempo posible y las horas calculadas son provisionales.</p>
      <ul className="hs-lista">{paradas.map((p) => (
        <li key={p.id}><strong>{[p.motivo ?? 'Parada', p.equipo].filter(Boolean).join(' · ')}</strong>{p.desde ? ` · desde las ${horaBolivia(p.desde)}` : ''}: falta la hora de {p.falta}.
          {p.falta === 'fin' ? edita && <Fin turnoId={turnoId} id={p.id} /> : ' Anúlela en «Lo registrado» y anótela de nuevo con sus dos horas.'}</li>))}</ul>
    </div>
  );
}
function Fin({ turnoId, id }: { turnoId: string; id: string }) {
  const router = useRouter(), [hora, setHora] = useState(''), [error, setError] = useState<string | null>(null), [ocupado, empezar] = useTransition();
  return (
    <span className="hs-fin no-imprimir"><label>Hora de fin<input type="time" value={hora} onChange={(e) => { setHora(e.target.value); setError(null); }} /></label>
      <button type="button" className="boton secundario" disabled={ocupado || !hora} onClick={() => empezar(async () => {
        try { const r = await terminarParada(turnoId, id, hora); if (r.ok) router.refresh(); else setError(r.mensaje); } catch { setError('No se guardó. Vuelva a intentar.'); }
      })}>{ocupado ? 'Guardando…' : 'Guardar hora'}</button>
      {error && <span role="alert" className="mensaje-error">{error}</span>}</span>
  );
}
