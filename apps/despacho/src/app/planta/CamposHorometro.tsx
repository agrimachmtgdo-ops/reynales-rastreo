'use client';
import { useState } from 'react';
import { numeroHorometro } from '@/lib/turnos';
import { avisoHorometro } from '@/lib/estimado';

export type EquipoHorometro = { id: string; nombre: string; apertura: number | null; horarioH: number | null };

const horas = (n: number) => `${n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} h`;
const lectura = (n: number) => `${n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 })} h`;

/**
 * Plan harina (diseño H1): lectura del horómetro de cada extrusora al cerrar. La de apertura es la del cierre anterior;
 * solo en su primer turno (o si el horómetro se cambió) se escribe también. Muestra las horas en marcha y avisa si
 * difieren más de 30 minutos del horario menos las paradas.
 */
export default function CamposHorometro({ equipos }: { equipos: EquipoHorometro[] }) {
  const [cierre, setCierre] = useState<Record<string, string>>({});
  const [apertura, setApertura] = useState<Record<string, string>>({});
  if (equipos.length === 0) return null;
  const avisos: string[] = [];
  const filas = equipos.map((e) => {
    const c = numeroHorometro(cierre[e.id] ?? '');
    const aEscrita = numeroHorometro(apertura[e.id] ?? '');
    const a = aEscrita != null && !Number.isNaN(aEscrita) ? aEscrita : e.apertura;
    const marcha = c != null && !Number.isNaN(c) && a != null && c >= a ? Math.round((c - a) * 100) / 100 : null;
    const difMin = marcha != null && e.horarioH != null ? Math.round((marcha - e.horarioH) * 60) : null;
    if (avisoHorometro(difMin)) {
      avisos.push(`${e.nombre} marcó ${Math.abs(difMin!)} min ${difMin! < 0 ? 'menos' : 'más'} que el horario sin paradas.${difMin! < 0 ? ' ¿Falta anotar una parada? Puede anotarla (solo para el motivo del OEE) o cerrar igual.' : ''}`);
    }
    return { e, marcha, difMin };
  });
  return (
    <div className="pl-horometro">
      <div className="pl-horometro-fila pl-horometro-cabeza">
        <span>Extrusora</span><span>Al abrir</span><span>Al cerrar</span><span>En marcha</span><span>Horario − paradas</span>
      </div>
      {filas.map(({ e, marcha, difMin }) => (
        <div key={e.id} className="pl-horometro-fila">
          <strong>{e.nombre}</strong>
          {/* Viene del cierre anterior; se cambia solo si el horómetro se reinició o se cambió. */}
          <input name={`horometro_ab_${e.id}`} inputMode="decimal" autoComplete="off" required placeholder="Al abrir" aria-label={`${e.nombre}: horómetro al abrir`}
            className={e.apertura != null && apertura[e.id] === undefined ? 'pl-horometro-previo' : undefined}
            value={apertura[e.id] ?? (e.apertura != null ? lectura(e.apertura).replace(' h', '') : '')}
            onChange={(ev) => setApertura({ ...apertura, [e.id]: ev.target.value })} />
          <input name={`horometro_${e.id}`} inputMode="decimal" autoComplete="off" required placeholder="Al cerrar" aria-label={`${e.nombre}: horómetro al cerrar`}
            value={cierre[e.id] ?? ''} onChange={(ev) => setCierre({ ...cierre, [e.id]: ev.target.value })} />
          <strong>{marcha != null ? horas(marcha) : '—'}</strong>
          <span className={avisoHorometro(difMin) ? 'oro' : difMin != null ? 'verde' : undefined}>
            {e.horarioH != null ? horas(e.horarioH) : '—'}{difMin != null ? (avisoHorometro(difMin) ? ` · ${Math.abs(difMin)} min de diferencia` : ' ✓') : ''}
          </span>
        </div>
      ))}
      {avisos.map((a) => <p key={a} role="status" className="pl-horometro-aviso">{a}</p>)}
      <p className="ayuda">La lectura «al abrir» viene del cierre del turno anterior; solo se escribe la de cierre (en horas, con coma decimal: 4.523,6). Cambie la de apertura solo si el horómetro se reinició o se cambió.
        {equipos.some((e) => e.apertura == null) ? ' Es el primer turno con horómetro de alguna extrusora: escriba también su lectura al abrir.' : ''}</p>
    </div>
  );
}
