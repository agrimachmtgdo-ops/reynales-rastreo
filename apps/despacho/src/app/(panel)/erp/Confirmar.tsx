'use client';
import { useEffect, useRef } from 'react';
import { useEnvio } from './Envio';

/**
 * Botón que pide confirmación en un diálogo antes de enviar el formulario que lo contiene.
 * Con `motivo`, el diálogo exige escribir el motivo (campo «motivo» del formulario).
 * 16-dic-2026: antes de abrir revisa los campos del formulario que están fuera del diálogo; al abrir enfoca el motivo
 * (o el primer campo del diálogo); el botón de confirmar no envía dos veces y dice «Guardando…».
 */
export default function Confirmar({ texto, titulo, detalle, confirmar, peligro = false, motivo = false, nombreMotivo = 'motivo', claseBoton, children }: {
  texto: string; titulo: string; detalle?: string; confirmar: string; peligro?: boolean; motivo?: boolean; nombreMotivo?: string;
  claseBoton?: string; children?: React.ReactNode;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  const boton = useRef<HTMLButtonElement>(null);
  const pending = useEnvio(boton);
  const estuvo = useRef(false);
  useEffect(() => {
    // Terminado el envío (bien o con error), el diálogo se cierra para no confirmar dos veces.
    if (pending) estuvo.current = true;
    else if (estuvo.current) { estuvo.current = false; ref.current?.close(); }
  }, [pending]);

  const abrir = (e: React.MouseEvent<HTMLButtonElement>) => {
    const d = ref.current;
    const form = e.currentTarget.form;
    if (!d) return;
    if (form) {
      for (const el of Array.from(form.elements)) {
        if (d.contains(el) || !('checkValidity' in el)) continue;
        const campo = el as HTMLInputElement;
        if (!campo.willValidate || campo.checkValidity()) continue;
        campo.reportValidity();
        return;
      }
    }
    d.showModal();
    const primero = d.querySelector<HTMLElement>(`textarea[name="${nombreMotivo}"]`)
      ?? d.querySelector<HTMLElement>('input:not([type=hidden]):not([disabled]), select:not([disabled]), textarea:not([disabled])');
    primero?.focus();
  };

  return (
    <>
      <button type="button" className={claseBoton ?? `boton boton-chico secundario${peligro ? ' erp-texto-peligro' : ''}`} onClick={abrir}>{texto}</button>
      <dialog ref={ref} className="erp-dialogo" onClick={(e) => { if (e.target === ref.current && !pending) ref.current?.close(); }}>
        <div className="erp-dialogo-cuerpo">
          <h2>{titulo}</h2>
          {detalle ? <p>{detalle}</p> : null}
          {children}
          {motivo ? (
            <label className="erp-campo">Motivo <span className="erp-obligatorio">obligatorio</span>
              <textarea name={nombreMotivo} required maxLength={300} rows={3} />
            </label>
          ) : null}
          <div className="erp-dialogo-botones">
            <button type="button" className="boton secundario" disabled={pending} onClick={() => ref.current?.close()}>Cancelar</button>
            <button ref={boton} type="submit" className={`boton${peligro ? ' peligro' : ''}`} disabled={pending} aria-busy={pending || undefined}>
              {pending ? 'Guardando…' : confirmar}
            </button>
          </div>
        </div>
      </dialog>
    </>
  );
}
