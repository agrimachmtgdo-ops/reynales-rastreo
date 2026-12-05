'use client';
import { useState } from 'react';
import { atajoFecha } from '@/lib/tareas';

const ATAJOS = [
  { id: 'hora', texto: 'En 1 h' },
  { id: 'manana', texto: 'Mañana' },
  { id: 'tres', texto: 'En 3 días' },
  { id: 'semana', texto: 'Próxima semana' },
] as const;

/**
 * Fecha y hora de una tarea (hora de La Paz) con atajos. Con `sinSiguiente`, agrega el atajo
 * «Sin siguiente», que manda sin_siguiente=si y deja el siguiente paso vacío.
 */
export default function CampoCuando({
  nombre, etiqueta, inicial = '', sinSiguiente = false, sinHora = false,
}: { nombre: string; etiqueta: string; inicial?: string; sinSiguiente?: boolean; sinHora?: boolean }) {
  const [valor, setValor] = useState(inicial);
  const [ninguno, setNinguno] = useState(false);
  return (
    <div className="tar-cuando">
      <label>
        {etiqueta}
        <input type="datetime-local" name={nombre} value={ninguno ? '' : valor} disabled={ninguno} step={300}
          onChange={(e) => setValor(e.target.value)} required={!sinSiguiente} />
      </label>
      <div className="tar-atajos" role="group" aria-label="Atajos de fecha">
        {ATAJOS.filter((a) => !(sinHora && a.id === 'hora')).map((a) => {
          const v = atajoFecha(a.id);
          return (
            <button key={a.id} type="button" className={`tar-chip${!ninguno && valor === v ? ' activo' : ''}`}
              onClick={() => { setNinguno(false); setValor(v); }}>{a.texto}</button>
          );
        })}
        {sinSiguiente && (
          <button type="button" className={`tar-chip${ninguno ? ' activo' : ''}`} aria-pressed={ninguno}
            onClick={() => setNinguno((x) => !x)}>Sin siguiente</button>
        )}
      </div>
      {sinSiguiente && <input type="hidden" name="sin_siguiente" value={ninguno ? 'si' : 'no'} />}
    </div>
  );
}
