'use client';
import { useEffect, useRef, type ReactNode } from 'react';

/** Barra de vistas. En el celular se desplaza de lado: al abrir, deja a la vista la que está elegida. */
export default function Vistas({ children }: { children: ReactNode }) {
  const barra = useRef<HTMLElement>(null);
  useEffect(() => {
    const n = barra.current, a = n?.querySelector<HTMLElement>('[aria-current]');
    if (n && a && n.scrollWidth > n.clientWidth) n.scrollLeft = a.offsetLeft - n.offsetLeft - (n.clientWidth - a.offsetWidth) / 2;
  });
  return <nav ref={barra} className="pg-vistas" aria-label="Vistas del Inicio">{children}</nav>;
}
