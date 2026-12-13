/**
 * P4 · Metas y umbrales por línea: lectura de los campos del formulario y la «mejor semana de 4» de una línea
 * pesada (meta de velocidad mientras se calibra). Puro, para poder probarlo.
 */

/** «85», «85 %», «1,23», «2.000» → número; vacío → null; texto → undefined (error). */
export function leerNumeroMeta(v: FormDataEntryValue | null | undefined): number | null | undefined {
  if (v === null || v === undefined) return null;
  const t = String(v).replace(/[%\s]/g, '');
  if (t === '' || t === '—') return null;
  const normal = /^\d{1,3}(\.\d{3})+(,\d+)?$/.test(t) ? t.replace(/\./g, '').replace(',', '.') : t.replace(',', '.');
  const n = Number(normal);
  return Number.isFinite(n) ? n : undefined;
}

/** Semanas con datos y la mejor velocidad (lo real ÷ capacidad) de las últimas 4. */
export function mejorSemana(velocidades: (number | null)[]): { conDatos: number; mejor: number | null } {
  const v = velocidades.filter((x): x is number => x !== null && Number.isFinite(x));
  return { conDatos: v.length, mejor: v.length ? Math.max(...v) : null };
}
