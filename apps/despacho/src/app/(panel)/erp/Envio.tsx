'use client';
import { useEffect, useRef } from 'react';
import { useFormStatus } from 'react-dom';

/*
 * Envío una sola vez (16-dic-2026): un doble clic o un Enter repetido mandaba el formulario dos veces.
 * El botón se desactiva y dice «Guardando…» mientras el servidor responde (useFormStatus), y un guardián en el
 * formulario descarta un segundo envío que llegue antes de que React vuelva a pintar el botón.
 */
const protegidos = new WeakSet<HTMLFormElement>();

function proteger(form: HTMLFormElement) {
  if (protegidos.has(form)) return;
  protegidos.add(form);
  form.addEventListener('submit', (e) => {
    if (form.dataset.enviando) { e.preventDefault(); e.stopImmediatePropagation(); return; }
    form.dataset.enviando = '1';
    // Por si el envío no llega a empezar (p. ej. lo canceló otro manejador), se libera solo.
    window.setTimeout(() => { delete form.dataset.enviando; }, 15000);
  }, true);
}

/** Libera el guardián cuando termina el envío y devuelve si se está enviando. */
export function useEnvio(ref: React.RefObject<HTMLElement | null>) {
  const { pending } = useFormStatus();
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    proteger(form);
    if (!pending) delete form.dataset.enviando;
  }, [pending, ref]);
  return pending;
}

/** Botón de envío con «Guardando…» y sin doble envío. */
export default function BotonEnviar({ texto, className = 'boton', disabled = false, name, value }: {
  texto: React.ReactNode; className?: string; disabled?: boolean; name?: string; value?: string;
}) {
  const ref = useRef<HTMLButtonElement>(null);
  const pending = useEnvio(ref);
  return (
    <button ref={ref} type="submit" className={className} disabled={disabled || pending} aria-busy={pending || undefined} name={name} value={value}>
      {pending ? 'Guardando…' : texto}
    </button>
  );
}
