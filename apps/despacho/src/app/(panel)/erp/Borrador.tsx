'use client';
import { useEffect, useRef, useState } from 'react';
import { usePathname, useSearchParams } from 'next/navigation';

/*
 * Borrador de un formulario (16-dic-2026): un error del servidor ya no borra lo escrito.
 * Al enviar se guardan los campos en sessionStorage (clave: la ruta del formulario) y se manda «volver_error» con esa
 * ruta, para que un error vuelva al mismo formulario. Si la página llega con ?error=, se recuperan los campos; si el
 * formulario se abre sin error, o una acción sale bien (?ok=), el borrador se borra.
 */
const PREFIJO = 'erp-borrador:';
type Valores = Record<string, string[]>;

function rutaSinAviso(pathname: string, params: URLSearchParams) {
  const q = new URLSearchParams(params);
  q.delete('ok'); q.delete('error'); q.delete('intento');
  const s = q.toString();
  return s ? `${pathname}?${s}` : pathname;
}

function leerCampos(form: HTMLFormElement): Valores {
  const v: Valores = {};
  for (const el of Array.from(form.elements)) {
    const c = el as HTMLInputElement;
    if (!c.name || c.name === 'volver' || c.name === 'volver_error') continue;
    if (c instanceof HTMLButtonElement || ['hidden', 'file', 'submit', 'button', 'password'].includes(c.type)) continue;
    const k = c.name;
    if (c.type === 'checkbox' || c.type === 'radio') { if (c.checked) (v[k] ??= []).push(`✓${c.value}`); else v[k] ??= []; continue; }
    (v[k] ??= []).push(c.value);
  }
  return v;
}

function ponerCampos(form: HTMLFormElement, v: Valores) {
  const vistos: Record<string, number> = {};
  for (const el of Array.from(form.elements)) {
    const c = el as HTMLInputElement;
    const lista = c.name ? v[c.name] : undefined;
    if (!lista || c instanceof HTMLButtonElement || ['hidden', 'file', 'submit', 'button', 'password'].includes(c.type)) continue;
    if (c.type === 'checkbox' || c.type === 'radio') c.checked = lista.includes(`✓${c.value}`);
    else {
      const i = vistos[c.name] ?? 0;
      vistos[c.name] = i + 1;
      if (lista[i] !== undefined) c.value = lista[i] ?? '';
    }
    c.dispatchEvent(new Event('input', { bubbles: true }));
    c.dispatchEvent(new Event('change', { bubbles: true }));
  }
}

/** Va dentro del <form>. Muestra además el error si la página no lo muestra ya. */
export default function Borrador() {
  const ref = useRef<HTMLInputElement>(null);
  const pathname = usePathname();
  const params = useSearchParams();
  const error = params.get('error');
  // Cambia en cada rechazo: si se repite el mismo mensaje, igual se recupera lo escrito.
  const intento = params.get('intento');
  const [verError, setVerError] = useState(false);
  const ruta = rutaSinAviso(pathname, new URLSearchParams(params.toString()));

  useEffect(() => {
    const form = ref.current?.form;
    if (!form) return;
    const clave = PREFIJO + ruta;
    try {
      const guardado = sessionStorage.getItem(clave);
      if (error && guardado) ponerCampos(form, JSON.parse(guardado) as Valores);
      else if (!error) sessionStorage.removeItem(clave);
    } catch { /* sin sessionStorage: sigue sin borrador */ }
    setVerError(!!error && !document.querySelector('.erp-toast.error'));
    const guardar = () => { try { sessionStorage.setItem(clave, JSON.stringify(leerCampos(form))); } catch { /* lleno o bloqueado */ } };
    form.addEventListener('submit', guardar);
    return () => form.removeEventListener('submit', guardar);
  }, [ruta, error, intento]);

  return (
    <>
      <input ref={ref} type="hidden" name="volver_error" value={ruta} />
      {verError && error ? <div className="erp-toast error" role="alert">{error}</div> : null}
    </>
  );
}

/** Tras una acción que salió bien, se borran los borradores guardados. */
export function LimpiarBorradores() {
  useEffect(() => {
    try {
      for (let i = sessionStorage.length - 1; i >= 0; i--) {
        const k = sessionStorage.key(i);
        if (k?.startsWith(PREFIJO)) sessionStorage.removeItem(k);
      }
    } catch { /* nada */ }
  }, []);
  return null;
}
