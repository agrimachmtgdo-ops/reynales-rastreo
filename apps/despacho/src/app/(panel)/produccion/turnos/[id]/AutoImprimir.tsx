'use client';
import { useEffect } from 'react';

/** Turnos v3: «Imprimir parte del turno» desde el menú ⋮ abre la ficha con ?imprimir=1 y el diálogo de impresión. */
export default function AutoImprimir() {
  useEffect(() => {
    const id = window.setTimeout(() => window.print(), 400);
    return () => window.clearTimeout(id);
  }, []);
  return null;
}
