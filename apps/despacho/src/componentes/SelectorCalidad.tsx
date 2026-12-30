'use client';
import { useId, useState } from 'react';
import { avisosDe, type CandidatoCalidad } from '@/lib/calidadSalidas';
import './salidas.css';

/** Elegir a una persona para Calidad y ver antes qué perfil le falta o si trabaja en producción. Solo informa: no cambia permisos ni designa. */
export default function SelectorCalidad({ etiqueta, personas, candidatos, nombre }: {
  etiqueta: string; personas: { id: string; nombre: string }[]; candidatos: CandidatoCalidad[] | null; /** Nombre del campo; sin él solo sirve para consultar. */ nombre?: string;
}) {
  const [elegida, setElegida] = useState('');
  const id = useId();
  const avisos = avisosDe(candidatos, elegida);
  return (
    <div className="selector-calidad">
      <label>{etiqueta}<select name={nombre} required={Boolean(nombre)} value={elegida} onChange={(e) => setElegida(e.target.value)} aria-describedby={`${id}-a`}>
        <option value="" disabled>Elija</option>{personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
      </select></label>
      <div id={`${id}-a`} aria-live="polite">
        {elegida && avisos && (avisos.length === 0 ? <p className="ayuda">Tiene el perfil y no trabaja en producción.</p>
          : <div className="aviso-lotes"><strong>Antes de designar</strong><ul>{avisos.map((a) => <li key={a.texto}>{a.texto}</li>)}</ul></div>)}
        {elegida && !avisos && <p className="ayuda">No se pudo revisar su perfil ni si trabaja en producción.</p>}
      </div>
    </div>
  );
}
