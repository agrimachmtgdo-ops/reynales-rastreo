import { hoyBolivia, formatoPct } from '@/lib/reportes';
import { ventanaHasta, type Indicador, type Tramo } from '@/lib/evaluacion';

export type Pestana = 'puntaje' | 'costos';

const fechaValida = (f: unknown): f is string => typeof f === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(f) && !Number.isNaN(Date.parse(f));
const uuid = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f-]{36}$/i.test(v);

/** Filtros de la evaluación: ventana de 90 días que termina en «hasta» (hoy por defecto) y tramo. */
export function leerFiltrosEvaluacion(p: Record<string, string | string[] | undefined>) {
  const hoy = hoyBolivia();
  const hasta = fechaValida(p.hasta) && p.hasta <= hoy ? p.hasta : hoy;
  const { desde } = ventanaHasta(hasta);
  const tramo: Tramo = p.tramo === '2' ? 2 : 1;
  const pestana: Pestana = p.pestana === 'costos' ? 'costos' : 'puntaje';
  return { desde, hasta, tramo, transportista: uuid(p.transportista) ? p.transportista : undefined, pestana };
}

export function parametrosEvaluacion(f: { hasta: string; tramo?: Tramo; transportista?: string; pestana?: Pestana }, extra: Record<string, string> = {}): string {
  const q = new URLSearchParams({ hasta: f.hasta, ...extra });
  if (f.tramo === 2) q.set('tramo', '2');
  if (f.transportista) q.set('transportista', f.transportista);
  if (f.pestana === 'costos') q.set('pestana', 'costos');
  return q.toString();
}

/** «96 %» con «24 de 25» debajo; GPS con los viajes medidos. */
export function textoIndicador(i: Indicador): { valor: string; detalle: string } {
  if (i.valor === null) return { valor: '—', detalle: i.pesoBase === 0 ? 'no aplica' : i.id === 'calidad' ? 'sin inspección' : 'sin medir' };
  const detalle = i.id === 'senal' ? `${i.den} ${i.den === 1 ? 'viaje' : 'viajes'}` : `${i.num} de ${i.den}`;
  return { valor: formatoPct(i.valor), detalle };
}

export const formatoPuntaje = (p: number | null) => (p === null ? '—' : String(Math.round(p)));
export const pctEntero = (x: number) => `${Math.round(x * 100)}`;

/** «▲ 3» / «▼ 6» / «= igual» / null. */
export function variacion(actual: number | null, anterior: number | null): string | null {
  if (actual === null || anterior === null) return null;
  const d = Math.round(actual) - Math.round(anterior);
  if (d === 0) return '= igual';
  return `${d > 0 ? '▲' : '▼'} ${Math.abs(d)}`;
}
