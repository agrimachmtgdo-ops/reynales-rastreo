'use client';
import { useEffect, useRef } from 'react';
import { marcarLeida } from './acciones';

/** Al abrir una conversación con mensajes nuevos, la marca como leída (una vez). */
export function MarcarLeida({ conversacion, noLeidos }: { conversacion: string; noLeidos: number }) {
  const hecho = useRef<string | null>(null);
  useEffect(() => {
    if (noLeidos > 0 && hecho.current !== conversacion) {
      hecho.current = conversacion;
      void marcarLeida(conversacion);
    }
  }, [conversacion, noLeidos]);
  return null;
}

/** Baja al último mensaje al abrir la conversación. */
export function AlFinal({ clave }: { clave: string }) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => { ref.current?.scrollIntoView({ block: 'end' }); }, [clave]);
  return <div ref={ref} />;
}
