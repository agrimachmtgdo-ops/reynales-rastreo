'use client';
import { useCallback, useEffect, useId, useReducer, useRef, type ReactNode } from 'react';
import { pasoConfirmar, type AccionConfirmar, type EstadoConfirmar, type OpcionesConfirmar, type Respuesta } from '@/lib/confirmacion';

/**
 * C4 · Diálogo compartido para confirmar antes de anular, quitar o reemplazar (reemplaza window.confirm).
 * role="alertdialog", título con la pregunta, texto con la consecuencia, «Volver» y el botón con el verbo
 * (rojo solo si no se puede deshacer). El foco queda dentro (dialog modal), Esc cierra y el foco vuelve al
 * botón que lo abrió. Con `motivo`, pide un motivo obligatorio.
 *
 * Uso: const { pedir, dialogo } = useConfirmar();  …  const r = await pedir({ titulo, texto, accion });
 *      if (!r.ok) return;   y poner {dialogo} en el JSX.
 */
export function useConfirmar(): { pedir: (o: OpcionesConfirmar) => Promise<Respuesta>; dialogo: ReactNode } {
  const resolver = useRef<((r: Respuesta) => void) | null>(null);
  const [estado, despachar] = useReducer((e: EstadoConfirmar, a: AccionConfirmar) => {
    const { estado: nuevo, respuesta } = pasoConfirmar(e, a);
    if (respuesta) {
      const r = resolver.current;
      resolver.current = null;
      // Se responde después del render para no actualizar a otro componente mientras React pinta este.
      if (r) queueMicrotask(() => r(respuesta));
    }
    return nuevo;
  }, { fase: 'cerrado' });
  const pedir = useCallback((opciones: OpcionesConfirmar) => new Promise<Respuesta>((ok) => {
    resolver.current?.({ ok: false });
    resolver.current = ok;
    despachar({ tipo: 'abrir', opciones });
  }), []);
  return { pedir, dialogo: <DialogoConfirmar estado={estado} despachar={despachar} /> };
}

function DialogoConfirmar({ estado, despachar }: { estado: EstadoConfirmar; despachar: (a: AccionConfirmar) => void }) {
  const ventana = useRef<HTMLDialogElement>(null);
  const volver = useRef<HTMLButtonElement>(null);
  const campo = useRef<HTMLTextAreaElement>(null);
  const origen = useRef<HTMLElement | null>(null);
  const id = useId();
  const abierto = estado.fase === 'abierto';

  useEffect(() => {
    const d = ventana.current;
    if (!d) return;
    if (abierto && !d.open) {
      origen.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      d.showModal();
      // Con motivo, el foco va al campo; si no, a «Volver» (lo más seguro ante una acción que no se deshace).
      (campo.current ?? volver.current)?.focus();
    } else if (!abierto && d.open) {
      d.close();
    }
    if (!abierto && origen.current) {
      const o = origen.current;
      origen.current = null;
      if (o.isConnected) o.focus();
    }
  }, [abierto]);

  const o = abierto ? estado.opciones : null;
  const motivo = abierto ? estado.motivo : '';
  const error = abierto ? estado.error : null;
  const peligro = !!o?.peligro;
  return (
    <dialog ref={ventana} className="dialogo-confirmar" role="alertdialog" aria-modal="true"
      aria-labelledby={`${id}-t`} aria-describedby={o?.texto ? `${id}-d` : undefined}
      onCancel={(e) => { e.preventDefault(); despachar({ tipo: 'cancelar' }); }}>
      {o && (
        // Un div y no un form: el diálogo puede quedar dentro del formulario que lo abre (no se anidan formularios).
        <div className="dialogo-cuerpo">
          <h2 id={`${id}-t`}>{o.titulo}</h2>
          {o.texto && <p id={`${id}-d`}>{o.texto}</p>}
          {o.motivo && (
            <label className="dialogo-motivo">
              <span>{o.motivo.etiqueta ?? 'Motivo'} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
              <textarea ref={campo} rows={2} required aria-required="true" maxLength={o.motivo.maximo ?? 500}
                placeholder={o.motivo.placeholder} value={motivo}
                aria-invalid={error ? true : undefined} aria-describedby={error ? `${id}-e` : undefined}
                onChange={(e) => despachar({ tipo: 'escribir', motivo: e.target.value })} />
              {error && <small id={`${id}-e`} className="dialogo-error" role="alert">{error}</small>}
            </label>
          )}
          <div className="dialogo-botones">
            <button ref={volver} type="button" className="boton-cancelar" onClick={() => despachar({ tipo: 'cancelar' })}>Volver</button>
            <button type="button" className={`boton ${peligro ? 'peligro' : ''}`} onClick={() => despachar({ tipo: 'confirmar' })}>{o.accion}</button>
          </div>
        </div>
      )}
    </dialog>
  );
}
