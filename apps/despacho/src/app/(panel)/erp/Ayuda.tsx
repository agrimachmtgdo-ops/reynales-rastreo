'use client';
import { useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';

/**
 * «?» de ayuda junto al título (16-dic-2026). Las reglas largas ya no ocupan una fila propia: se abren en un globo.
 * Se coloca en el hueco que deja el Encabezado de la misma pantalla; si la pantalla no tiene encabezado, queda donde está.
 */
export default function Ayuda({ children }: { children: React.ReactNode }) {
  const ref = useRef<HTMLSpanElement>(null);
  const [hueco, setHueco] = useState<Element | null>(null);
  const [listo, setListo] = useState(false);
  useLayoutEffect(() => {
    const zona = ref.current?.closest('.erp-contenido') ?? document;
    setHueco(zona.querySelector('.erp-encabezado .erp-ayuda-hueco'));
    setListo(true);
  }, []);
  const globo = (
    <details className="erp-como">
      <summary aria-label="¿Cómo funciona?" title="¿Cómo funciona?">?</summary>
      <div className="erp-como-panel">{children}</div>
    </details>
  );
  return (
    <>
      <span ref={ref} hidden />
      {listo ? (hueco ? createPortal(globo, hueco) : globo) : null}
    </>
  );
}
