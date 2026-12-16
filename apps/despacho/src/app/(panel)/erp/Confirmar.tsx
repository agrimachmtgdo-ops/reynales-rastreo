'use client';
import { useRef } from 'react';

/**
 * Botón que pide confirmación en un diálogo antes de enviar el formulario que lo contiene.
 * Con `motivo`, el diálogo exige escribir el motivo (campo «motivo» del formulario).
 */
export default function Confirmar({ texto, titulo, detalle, confirmar, peligro = false, motivo = false, nombreMotivo = 'motivo', claseBoton, children }: {
  texto: string; titulo: string; detalle?: string; confirmar: string; peligro?: boolean; motivo?: boolean; nombreMotivo?: string;
  claseBoton?: string; children?: React.ReactNode;
}) {
  const ref = useRef<HTMLDialogElement>(null);
  return (
    <>
      <button type="button" className={claseBoton ?? `boton boton-chico secundario${peligro ? ' erp-texto-peligro' : ''}`} onClick={() => ref.current?.showModal()}>{texto}</button>
      <dialog ref={ref} className="erp-dialogo" onClick={(e) => { if (e.target === ref.current) ref.current?.close(); }}>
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
            <button type="button" className="boton secundario" onClick={() => ref.current?.close()}>Cancelar</button>
            <button type="submit" className={`boton${peligro ? ' peligro' : ''}`}>{confirmar}</button>
          </div>
        </div>
      </dialog>
    </>
  );
}
