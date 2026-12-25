'use client';
import { useEffect, useRef } from 'react';

/** Botón que abre un formulario en una ventana. Se cierra solo cuando el formulario informa que guardó. */
export default function Dialogo({ boton, titulo, clase = 'boton secundario boton-chico', children }: { boton: string; titulo: string; clase?: string; children: React.ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    let t: number | undefined;
    const o = new MutationObserver(() => { if (d.open && d.querySelector('.mensaje-ok') && t === undefined) t = window.setTimeout(() => { t = undefined; d.close(); }, 1200); });
    o.observe(d, { childList: true, subtree: true });
    return () => { o.disconnect(); window.clearTimeout(t); };
  }, []);
  return (
    <>
      <button type="button" className={clase} onClick={() => ref.current?.showModal()}>{boton}</button>
      <dialog ref={ref} className="gd-dialogo" aria-label={titulo}>
        <div className="gd-dialogo-cuerpo">
          <h2>{titulo}</h2>
          {children}
          <button type="button" className="boton-texto gd-dialogo-cerrar" onClick={() => ref.current?.close()}>Cerrar</button>
        </div>
      </dialog>
    </>
  );
}
