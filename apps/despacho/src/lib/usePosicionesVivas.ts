'use client';
import { useEffect, useState } from 'react';
import { EVENTO_POSICION, type PosicionViva } from '@/lib/enVivo';

/** Posiciones de camiones llegadas por tiempo real después de cargar la página (las publica RefrescoEnVivo). */
export function usePosicionesVivas(): Record<string, PosicionViva> {
  const [vivas, setVivas] = useState<Record<string, PosicionViva>>({});
  useEffect(() => {
    const alLlegar = (e: Event) => {
      const p = (e as CustomEvent<PosicionViva>).detail;
      if (p?.id) setVivas((v) => ({ ...v, [p.id]: p }));
    };
    window.addEventListener(EVENTO_POSICION, alLlegar);
    return () => window.removeEventListener(EVENTO_POSICION, alLlegar);
  }, []);
  return vivas;
}

/** Publica una posición para los mapas de la página. */
export function publicarPosicion(p: PosicionViva) {
  window.dispatchEvent(new CustomEvent<PosicionViva>(EVENTO_POSICION, { detail: p }));
}
