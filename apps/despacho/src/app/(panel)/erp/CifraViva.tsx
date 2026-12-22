'use client';
import { useEffect, useRef, useState } from 'react';
import { leerMonto } from '@/lib/erp';

/** El mismo lector de montos que usa el servidor: «20.000» son veinte mil. */
const leerNumero = (v: string): number => leerMonto(v) ?? 0;

/**
 * Cifra del resumen que se recalcula mientras se escribe.
 * modo «lineas»: suma cant_i × precio_i de `filas` líneas. modo «por»: campo × factor (p. ej. precio por t × toneladas).
 * modo «suma»: suma campo_0, campo_1… de `filas` casillas.
 * modo «campo»: el valor del campo tal cual. modo «producto»: campo × campo2 (toneladas × precio).
 * modo «marcados»: suma el data-monto de las casillas marcadas con nombre `campo` (o las cuenta, con `contar`);
 *   con `soloMoneda` solo las que tienen data-moneda igual.
 * Después: resultado = (negar ? −t : t) + base + campo `mas` − campo `menos`. Con `requiere`, muestra «—» si ese campo está vacío.
 */
export default function CifraViva({
  modo, filas = 0, campo = '', campo2 = '', factor = 1, moneda = 'BOB', campoMoneda, grande = false,
  base = 0, mas, menos, negar = false, contar = false, soloMoneda, formato = 'dinero', requiere, clase,
}: {
  modo: 'suma' | 'lineas' | 'por' | 'campo' | 'producto' | 'marcados'; filas?: number; campo?: string; campo2?: string; factor?: number;
  moneda?: 'BOB' | 'USD'; campoMoneda?: string; grande?: boolean; base?: number; mas?: string; menos?: string; negar?: boolean;
  contar?: boolean; soloMoneda?: 'BOB' | 'USD'; formato?: 'dinero' | 'numero' | 'kg'; requiere?: string; clase?: string;
}) {
  const ref = useRef<HTMLSpanElement>(null);
  const [texto, setTexto] = useState('—');
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const val = (n: string) => {
      const el = form.elements.namedItem(n);
      if (el instanceof RadioNodeList) return el.value;
      return el && 'value' in el ? String((el as unknown as { value: string }).value) : '';
    };
    const calcular = () => {
      if (requiere && !val(requiere).trim()) { setTexto('—'); return; }
      let t = 0;
      if (modo === 'suma') for (let i = 0; i < filas; i++) t += leerNumero(val(`${campo}_${i}`));
      else if (modo === 'lineas') for (let i = 0; i < filas; i++) t += leerNumero(val(`cant_${i}`)) * leerNumero(val(`precio_${i}`));
      else if (modo === 'producto') t = leerNumero(val(campo)) * leerNumero(val(campo2));
      else if (modo === 'marcados') {
        form.querySelectorAll<HTMLInputElement>('input[type="checkbox"]').forEach((c) => {
          if (c.name !== campo || !c.checked || (soloMoneda && c.dataset.moneda !== soloMoneda)) return;
          t += contar ? 1 : Number(c.dataset.monto ?? 0) || 0;
        });
      } else t = leerNumero(val(campo)) * (modo === 'por' ? factor : 1);
      t = (negar ? -t : t) + base + (mas ? leerNumero(val(mas)) : 0) - (menos ? leerNumero(val(menos)) : 0);
      if (formato === 'numero') { setTexto(t.toLocaleString('es-BO', { maximumFractionDigits: 2 })); return; }
      if (formato === 'kg') { setTexto(`${t.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`); return; }
      const m = soloMoneda ?? ((campoMoneda && val(campoMoneda)) || moneda);
      setTexto(`${m === 'USD' ? 'USD' : 'Bs'} ${t.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
    };
    calcular();
    form.addEventListener('input', calcular);
    form.addEventListener('change', calcular);
    return () => { form.removeEventListener('input', calcular); form.removeEventListener('change', calcular); };
  }, [modo, filas, campo, campo2, factor, moneda, campoMoneda, base, mas, menos, negar, contar, soloMoneda, formato, requiere]);
  return <span ref={ref} className={[grande ? 'erp-total' : '', clase ?? ''].join(' ').trim() || undefined}>{texto}</span>;
}
