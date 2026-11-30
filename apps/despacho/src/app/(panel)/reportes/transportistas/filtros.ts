import { leerFiltrosCumplimiento } from '@/lib/cumplimiento';
import { formatoPct } from '@/lib/reportes';
import type { Indicador } from '@/lib/evaluacion';

export type Pestana = 'servicio' | 'costos';

/** Filtros de la evaluación de transportistas: por defecto, el mes en curso. */
export function leerFiltrosEvaluacion(p: Record<string, string | string[] | undefined>) {
  const f = leerFiltrosCumplimiento(p);
  const t = typeof p.transportista === 'string' && /^[0-9a-f-]{36}$/i.test(p.transportista) ? p.transportista : undefined;
  const pestana: Pestana = p.pestana === 'costos' ? 'costos' : 'servicio';
  return { desde: f.desde, hasta: f.hasta, transportista: t, pestana };
}

export function parametrosEvaluacion(f: { desde: string; hasta: string; transportista?: string }, extra: Record<string, string> = {}): string {
  const q = new URLSearchParams({ desde: f.desde, hasta: f.hasta, ...extra });
  if (f.transportista) q.set('transportista', f.transportista);
  return q.toString();
}

/** «96 %» con «24 de 25» debajo; señal en horas. */
export function textoIndicador(i: Indicador): { valor: string; detalle: string } {
  if (i.valor === null) return { valor: '—', detalle: i.den === 0 ? 'sin medir' : '' };
  const detalle = i.id === 'senal'
    ? (i.den < 120 ? `${i.num} de ${i.den} min` : `${Math.round(i.num / 60)} de ${Math.round(i.den / 60)} h`)
    : `${i.num} de ${i.den}`;
  return { valor: formatoPct(i.valor), detalle };
}

export const formatoPuntaje = (p: number | null) => (p === null ? '—' : p.toLocaleString('es-BO', { maximumFractionDigits: 1, minimumFractionDigits: 1 }));

/** «+2,5» / «−1,0» / null. */
export function variacion(actual: number | null, anterior: number | null): string | null {
  if (actual === null || anterior === null) return null;
  const d = Math.round((actual - anterior) * 10) / 10;
  if (d === 0) return '= igual';
  return `${d > 0 ? '▲ +' : '▼ −'}${Math.abs(d).toLocaleString('es-BO', { minimumFractionDigits: 1 })}`;
}
