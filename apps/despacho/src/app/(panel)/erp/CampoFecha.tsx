'use client';
import { useState } from 'react';
import { fechaBo } from '@/lib/fechas';

/** «31/12/2026» → «2026-12-31»; null si no es una fecha. */
function aIso(t: string): string | null {
  const m = /^\s*(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})\s*$/.exec(t);
  if (!m) return null;
  const f = new Date(Date.UTC(+m[3]!, +m[2]! - 1, +m[1]!));
  return f.getUTCDate() === +m[1]! && f.getUTCMonth() === +m[2]! - 1 ? f.toISOString().slice(0, 10) : null;
}

/**
 * Fecha escrita como DD/MM/AAAA, igual en cualquier navegador: el calendario nativo la muestra en el idioma del equipo.
 * El formulario envía AAAA-MM-DD en el campo `nombre`.
 */
export default function CampoFecha({ nombre, etiqueta, valor = null, min, max, obligatorio = true }: { nombre: string; etiqueta: string; valor?: string | null; min?: string; max?: string; obligatorio?: boolean }) {
  const [texto, setTexto] = useState(valor ? fechaBo(valor) : '');
  const iso = aIso(texto);
  const revisar = (el: HTMLInputElement) => {
    const v = aIso(el.value);
    el.setCustomValidity(!el.value.trim() ? '' : !v ? 'Escriba la fecha como DD/MM/AAAA.' : max && v > max ? `No puede ser posterior al ${fechaBo(max)}.` : min && v < min ? `No puede ser anterior al ${fechaBo(min)}.` : '');
  };
  return (
    <label className="erp-campo">{etiqueta}
      <input inputMode="numeric" autoComplete="off" placeholder="DD/MM/AAAA" size={11} maxLength={10} required={obligatorio} value={texto}
        onChange={(e) => {
          // Las barras se ponen solas al escribir; al borrar no se reponen.
          const v = e.target.value;
          const d = v.replace(/\D/g, '');
          const t = v.length > texto.length && /^\d+$/.test(v.replace(/\//g, '')) ? [d.slice(0, 2), d.slice(2, 4), d.slice(4, 8)].filter(Boolean).join('/') : v;
          e.target.value = t;
          revisar(e.target);
          setTexto(t);
        }} />
      <input type="hidden" name={nombre} value={iso ?? ''} />
    </label>
  );
}
