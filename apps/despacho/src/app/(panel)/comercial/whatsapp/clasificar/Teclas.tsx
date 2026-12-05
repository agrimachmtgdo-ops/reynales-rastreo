'use client';
import { useEffect } from 'react';

/** Teclas 1 a 5 eligen la opción (en computadora). No actúan mientras se escribe en un campo. */
export default function Teclas() {
  useEffect(() => {
    const alPulsar = (e: KeyboardEvent) => {
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      const t = e.target as HTMLElement | null;
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT' || t.isContentEditable)) return;
      const el = document.querySelector<HTMLElement>(`[data-tecla="${e.key}"]`);
      if (!el) return;
      e.preventDefault();
      if (el.tagName === 'SELECT') el.focus();
      else el.click();
    };
    window.addEventListener('keydown', alPulsar);
    return () => window.removeEventListener('keydown', alPulsar);
  }, []);
  return null;
}
