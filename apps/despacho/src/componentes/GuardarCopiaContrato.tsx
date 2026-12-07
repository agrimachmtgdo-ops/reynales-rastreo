'use client';
import { useEffect, useRef } from 'react';

/**
 * Guarda la copia en PDF del contrato cuando cambió de estado. Se llama desde el navegador al mostrarse la ficha
 * (no durante el dibujo de la página: Next no permite escribir mientras arma la página).
 */
export default function GuardarCopiaContrato({ guardar }: { guardar: () => Promise<void> }) {
  const hecho = useRef(false);
  useEffect(() => {
    if (hecho.current) return;
    hecho.current = true;
    guardar().catch(() => { /* se reintenta la próxima vez que se abra la ficha */ });
  }, [guardar]);
  return null;
}
