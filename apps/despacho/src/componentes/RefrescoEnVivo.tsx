'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { cambioImportante, posicionDe, type Fila } from '@/lib/enVivo';
import { publicarPosicion } from '@/lib/usePosicionesVivas';

/** Respaldo: notas o documentos que no cambian al camión ni a la misión. */
const RESPALDO_MS = 5 * 60_000;

/**
 * Mantiene al día una página de servidor (detalle de misión) sin recargarla con cada posición:
 * - Posición, velocidad o estado del teléfono → se mueve el camión en el mapa, en el navegador.
 * - Cambio de etapa u otro dato del camión (emergencia, demora, desvío, balanza…), camión nuevo o quitado,
 *   o cambio de la misión → se recarga la página (como máximo una vez cada 10 s).
 * - Cada 5 min como respaldo, al volver a la pestaña y al reconectarse el tiempo real (lo ocurrido durante el corte
 *   no llega por el canal).
 * Los campos que el usuario esté escribiendo no se pierden.
 */
export default function RefrescoEnVivo({ misionId }: { misionId: string }) {
  const router = useRouter();
  const [actualizado, setActualizado] = useState<Date | null>(null);
  const ultimo = useRef(0);
  const pendiente = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Última versión conocida de cada camión (llega completa por tiempo real).
  const filas = useRef(new Map<string, Fila>());

  useEffect(() => {
    // Otra misión: no se compara contra los camiones de la anterior.
    filas.current = new Map();
    let primeraVez = true;
    const refrescar = () => {
      if (document.visibilityState !== 'visible') return;
      const espera = Math.max(0, ultimo.current + 10_000 - Date.now());
      if (pendiente.current) return;
      pendiente.current = setTimeout(() => {
        pendiente.current = null;
        ultimo.current = Date.now();
        router.refresh();
        setActualizado(new Date());
      }, espera);
    };

    const alCambiarCamion = (cambio: { eventType: string; new: Fila; old: Fila }) => {
      if (cambio.eventType !== 'UPDATE') {
        // Camión agregado o quitado de la misión.
        refrescar();
        return;
      }
      const nueva = cambio.new;
      const id = typeof nueva.id === 'string' ? nueva.id : '';
      const previa = filas.current.get(id);
      filas.current.set(id, nueva);
      if (cambioImportante(previa, nueva)) {
        refrescar();
        return;
      }
      const posicion = posicionDe(nueva);
      if (posicion) {
        publicarPosicion(posicion);
        setActualizado(new Date());
      }
    };

    const supabase = crearClienteNavegador();
    const canal = supabase
      .channel(`mision-${misionId}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'asignaciones', filter: `mision_id=eq.${misionId}` }, alCambiarCamion)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'misiones', filter: `id=eq.${misionId}` }, refrescar)
      .subscribe((estado) => {
        // Al volver a conectarse (no la primera vez) se recarga: lo ocurrido durante el corte no llegó por el canal.
        if (estado === 'SUBSCRIBED') {
          if (!primeraVez) refrescar();
          primeraVez = false;
        }
      });
    const intervalo = setInterval(refrescar, RESPALDO_MS);
    const alVolver = () => document.visibilityState === 'visible' && refrescar();
    document.addEventListener('visibilitychange', alVolver);

    return () => {
      void supabase.removeChannel(canal);
      clearInterval(intervalo);
      document.removeEventListener('visibilitychange', alVolver);
      if (pendiente.current) clearTimeout(pendiente.current);
      pendiente.current = null;
    };
  }, [misionId, router]);

  return (
    <span className="refresco-en-vivo" aria-live="polite">
      <span className="punto-vivo" aria-hidden /> En vivo
      {actualizado && ` · actualizado ${actualizado.toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', timeZone: 'America/La_Paz' })}`}
    </span>
  );
}
