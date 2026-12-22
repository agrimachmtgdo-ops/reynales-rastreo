'use client';
import { useEffect, useState } from 'react';
import type { FilaRecordada } from '@/lib/porteria';

type Guardada = { leida: string; filas: FilaRecordada[] };

/**
 * Última lista válida de una fuente de Portería. Con `filas` la guarda en esta pestaña del navegador; con `null`
 * (la consulta falló) muestra la guardada con su hora. Es solo de consulta: no tiene botones ni semáforo.
 */
export default function UltimaLista({ clave, leida, filas }: { clave: string; leida: string; filas: FilaRecordada[] | null }) {
  const [guardada, setGuardada] = useState<Guardada | null>(null);
  useEffect(() => {
    try {
      if (filas) {
        sessionStorage.setItem(`porteria:${clave}`, JSON.stringify({ leida, filas } satisfies Guardada));
        setGuardada(null);
      } else {
        const t = sessionStorage.getItem(`porteria:${clave}`);
        setGuardada(t ? (JSON.parse(t) as Guardada) : null);
      }
    } catch { /* sin almacenamiento: no hay última lista que mostrar */ }
  }, [clave, leida, filas]);
  if (filas) return null;
  if (!guardada) return <p className="pt-vacio">No hay una lista anterior guardada en este equipo. Confirme por teléfono con logística o almacén.</p>;
  const hora = new Date(guardada.leida).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false });
  return (
    <div className="pt-ultima">
      <p><strong>Última lista leída: {hora}.</strong> Es solo de consulta y puede haber cambiado: no autoriza ninguna salida. Confirme con almacén.</p>
      {guardada.filas.length === 0 ? <p>A esa hora no había cargas.</p> : (
        <ul>{guardada.filas.map((f, i) => <li key={i}><strong>{f.titulo}</strong> · {f.texto}</li>)}</ul>
      )}
    </div>
  );
}
