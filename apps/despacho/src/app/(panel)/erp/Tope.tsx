'use client';
import { useEffect, useRef, useState } from 'react';
import { leerMonto } from '@/lib/erp';

/**
 * Tope de un monto escrito a mano (p. ej. Bs 1.000 por gasto de caja chica). Avisa mientras se escribe y no deja enviar
 * el formulario si se pasa (setCustomValidity). Con `aviso`, también avisa (sin bloquear) si pasa de ese otro monto.
 */
export default function Tope({ campo, max, mensaje, aviso, mensajeAviso }: {
  campo: string; max: number; mensaje: string; aviso?: number; mensajeAviso?: string;
}) {
  const ref = useRef<HTMLParagraphElement>(null);
  const [texto, setTexto] = useState<{ t: string; tono: 'error' | 'espera' } | null>(null);
  useEffect(() => {
    const form = ref.current?.closest('form');
    const el = form?.elements.namedItem(campo);
    if (!(el instanceof HTMLInputElement)) return;
    const revisar = () => {
      const n = leerMonto(el.value);
      if (n !== null && n > max) { el.setCustomValidity(mensaje); setTexto({ t: mensaje, tono: 'error' }); return; }
      el.setCustomValidity('');
      setTexto(n !== null && aviso !== undefined && n > aviso && mensajeAviso ? { t: mensajeAviso, tono: 'espera' } : null);
    };
    revisar();
    el.addEventListener('input', revisar);
    el.addEventListener('change', revisar);
    return () => { el.removeEventListener('input', revisar); el.removeEventListener('change', revisar); };
  }, [campo, max, mensaje, aviso, mensajeAviso]);
  return <p ref={ref} className={texto ? `erp-aviso ${texto.tono}` : undefined} role={texto?.tono === 'error' ? 'alert' : undefined} hidden={!texto}>{texto?.t}</p>;
}
