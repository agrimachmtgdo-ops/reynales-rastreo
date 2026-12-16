'use client';
import { useEffect, useRef, useState } from 'react';

function leerNumero(v: string): number {
  const t = v.trim().replace(/\s/g, '');
  if (!t) return 0;
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) ? n : 0;
}

/**
 * Cifra del resumen que se recalcula mientras se escribe.
 * modo «lineas»: suma cant_i × precio_i de `filas` líneas. modo «por»: campo × factor (p. ej. precio por t × toneladas).
 * modo «campo»: el valor del campo tal cual.
 */
export default function CifraViva({ modo, filas = 0, campo = '', factor = 1, moneda = 'BOB', campoMoneda, grande = false }: {
  modo: 'lineas' | 'por' | 'campo'; filas?: number; campo?: string; factor?: number; moneda?: 'BOB' | 'USD'; campoMoneda?: string; grande?: boolean;
}) {
  const ref = useRef<HTMLSpanElement>(null);
  const [texto, setTexto] = useState('—');
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const val = (n: string) => { const el = form.elements.namedItem(n); return el && "value" in el ? String((el as unknown as { value: string }).value) : ""; };
    const calcular = () => {
      let total = 0;
      if (modo === 'lineas') for (let i = 0; i < filas; i++) total += leerNumero(val(`cant_${i}`)) * leerNumero(val(`precio_${i}`));
      else total = leerNumero(val(campo)) * (modo === 'por' ? factor : 1);
      const m = (campoMoneda && val(campoMoneda)) || moneda;
      setTexto(`${m === 'USD' ? 'USD' : 'Bs'} ${total.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
    };
    calcular();
    form.addEventListener('input', calcular);
    form.addEventListener('change', calcular);
    return () => { form.removeEventListener('input', calcular); form.removeEventListener('change', calcular); };
  }, [modo, filas, campo, factor, moneda, campoMoneda]);
  return <span ref={ref} className={grande ? 'erp-total' : undefined}>{texto}</span>;
}
