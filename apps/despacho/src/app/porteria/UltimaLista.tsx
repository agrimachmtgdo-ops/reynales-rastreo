'use client';
import { useEffect, useState } from 'react';
import { fechaHoraBo } from '@/lib/fechas';
import { listaRecordada, olvidarDeOtros, recordarLista, type FilaRecordada } from '@/lib/porteria';

type Guardada = { leida: string; filas: FilaRecordada[] };

/**
 * Última lista válida de una fuente de Portería. Con `filas` la guarda en esta pestaña del navegador; con `null`
 * (la consulta falló) muestra la guardada con su hora. Es solo de consulta: no tiene botones ni semáforo.
 * Pertenece a quien la leyó: al entrar otra persona en el mismo equipo se borra y nunca se muestra.
 */
export default function UltimaLista({ usuario, clave, leida, filas }: { usuario: string; clave: string; leida: string; filas: FilaRecordada[] | null }) {
  const [guardada, setGuardada] = useState<Guardada | null>(null);
  useEffect(() => {
    try {
      olvidarDeOtros(sessionStorage, usuario);
      if (filas && usuario) recordarLista(sessionStorage, usuario, clave, leida, filas);
      setGuardada(filas ? null : listaRecordada(sessionStorage, usuario, clave));
    } catch { /* sin almacenamiento: no hay última lista que mostrar */ }
  }, [usuario, clave, leida, filas]);
  if (filas) return null;
  if (!guardada) return <p className="pt-vacio">No hay una lista anterior guardada en este equipo. Confirme por teléfono con logística o almacén.</p>;
  const hora = fechaHoraBo(guardada.leida);
  return (
    <div className="pt-ultima">
      <p><strong>Última lista leída: {hora}.</strong> Es solo de consulta y puede haber cambiado: no autoriza ninguna salida. Confirme con almacén.</p>
      {guardada.filas.length === 0 ? <p>A esa hora no había cargas.</p> : (
        <ul>{guardada.filas.map((f, i) => <li key={i}><strong>{f.titulo}</strong> · {f.texto}</li>)}</ul>
      )}
    </div>
  );
}
