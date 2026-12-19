'use client';
import { useState } from 'react';
import { cantidadTexto, mover, type MotivoBorrador } from '@/lib/borradorMermas';

/**
 * J3 (diseño «Jefe de turno J3 - borrador de mermas al cerrar el turno»): un contador por motivo. Lo aprovechado
 * (HIS-EXT) en big bag por cuartos y el descarte en bolsas. Envía borrador_<motivo_id> dentro del formulario.
 */
export default function CamposBorrador({ motivos, editable }: { motivos: MotivoBorrador[]; editable: boolean }) {
  const [valores, setValores] = useState<Record<string, number>>(() => Object.fromEntries(motivos.map((m) => [m.id, Number(m.cantidad) || 0])));
  const grupos = [
    { unidad: 'big_bag' as const, titulo: 'HIS-EXT · en big bag', ayuda: '¼ · ½ · ¾ · 1' },
    { unidad: 'bolsa' as const, titulo: 'Descarte · en bolsas', ayuda: 'n.º de bolsas' },
  ];
  return (
    <div className="jb-borrador">
      {grupos.map((g) => {
        const lista = motivos.filter((m) => m.unidad === g.unidad);
        if (!lista.length) return null;
        return (
          <fieldset key={g.unidad} className="jb-grupo" disabled={!editable}>
            <legend><b>{g.titulo}</b><small>{g.ayuda}</small></legend>
            {lista.map((m) => {
              const v = valores[m.id] ?? 0;
              const cambiar = (s: 1 | -1) => setValores((x) => ({ ...x, [m.id]: mover(x[m.id] ?? 0, m.unidad, s) }));
              return (
                <div key={m.id} className={`jb-fila ${m.unidad === 'big_bag' ? 'ancha' : ''}`}>
                  <span className="jb-nombre">{m.nombre}</span>
                  <div className="jb-contador">
                    <button type="button" onClick={() => cambiar(-1)} aria-label={`Restar a ${m.nombre}`} disabled={!editable || v <= 0}>−</button>
                    <output className={v > 0 ? 'jb-valor' : 'jb-valor cero'} aria-live="polite">{cantidadTexto(v, m.unidad)}</output>
                    <button type="button" onClick={() => cambiar(1)} aria-label={`Sumar a ${m.nombre}`} disabled={!editable}>+</button>
                  </div>
                  <input type="hidden" name={`borrador_${m.id}`} value={String(v)} />
                </div>
              );
            })}
            {g.unidad === 'big_bag' && <small className="ayuda">Cada toque suma o resta ¼. Si el big bag ya venía empezado del turno anterior, cuente solo lo que llenó su turno.</small>}
          </fieldset>
        );
      })}
    </div>
  );
}
