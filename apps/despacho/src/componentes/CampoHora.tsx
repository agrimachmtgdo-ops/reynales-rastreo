'use client';
import { useState } from 'react';
import { alEscribirHora, alSalirHora, HORA_24, partirMomento, unirMomento } from '@/lib/hora24';
import './campoHora.css';

type Comun = { name?: string; id?: string; required?: boolean; disabled?: boolean; readOnly?: boolean; 'aria-label'?: string; 'aria-invalid'?: boolean };

/** Hora de 24 horas (HH:MM), igual en cualquier equipo. Con `value` la gobierna el formulario; con `defaultValue`, ella misma. */
export default function CampoHora({ value, defaultValue = '', onChange, 'aria-invalid': mal, ...resto }: Comun & { value?: string; defaultValue?: string; onChange?: (hora: string) => void }) {
  const [propia, setPropia] = useState(defaultValue);
  const v = value ?? propia;
  const poner = (h: string) => { if (value === undefined) setPropia(h); onChange?.(h); };
  return <input {...resto} type="text" inputMode="numeric" autoComplete="off" className="campo-hora" placeholder="HH:MM" maxLength={5} pattern="([01][0-9]|2[0-3]):[0-5][0-9]" title="Hora de 24 horas, por ejemplo 19:05"
    value={v} aria-invalid={mal || (v.length === 5 && !HORA_24.test(v)) || undefined} onChange={(e) => poner(alEscribirHora(e.target.value))} onBlur={() => { const h = alSalirHora(v); if (h !== v) poner(h); }} />;
}

/** Fecha y hora de 24 horas en un solo dato («AAAA-MM-DDTHH:MM»). Incompleto vale vacío. */
export function CampoFechaHora({ name, defaultValue = '', onChange, parcial = false, max, required, disabled, etiqueta }: { name?: string; defaultValue?: string; onChange?: (momento: string) => void; /** Avisa también lo escrito a medias, para no tomarlo por vacío. */ parcial?: boolean; max?: string; required?: boolean; disabled?: boolean; /** Qué fecha es, para el lector de pantalla. */ etiqueta: string }) {
  const [[fecha, hora], setPartes] = useState(() => partirMomento(defaultValue));
  const poner = (f: string, h: string) => { setPartes([f, h]); onChange?.(unirMomento(f, h) || (parcial && (f || h) ? `${f}T${h}` : '')); };
  return (
    <span className="campo-fecha-hora">
      <input type="date" value={fecha} max={max?.slice(0, 10)} required={required} disabled={disabled} aria-label={`${etiqueta}: fecha`} onChange={(e) => poner(e.target.value, hora)} />
      <CampoHora value={hora} required={required || (!!fecha && !!name)} disabled={disabled} aria-label={`${etiqueta}: hora`} onChange={(h) => poner(fecha, h)} />
      {name && <input type="hidden" name={name} value={unirMomento(fecha, hora)} />}
    </span>
  );
}
