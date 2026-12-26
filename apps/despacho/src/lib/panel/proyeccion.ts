/**
 * Panel gerencial · con cuánto se cerraría el día si se cumplen los supuestos (01.02). Es una cuenta, no una orden: no dice a qué silo descargar ni autoriza a producir.
 * Producción posible = ritmo × el menor de tres tiempos: las horas que quedan, lo que tarda en llenarse el espacio y lo que alcanzan los insumos.
 */
import { cifra } from './modelo.ts';

const HORA = 3_600_000;
export interface Supuestos {
  /** Lo del día: lo anotado y, si hay un turno abierto, lo que se estima que ya hizo. */ hecho: number; /** Parte de `hecho` que es estimada y nadie anotó. */ sinAnotar?: number; /** null: no hay una meta válida. */ meta: number | null; horas: number; /** Horas que se espera estar parado. */ paradas: number; ritmo: number; envasado: number;
  /** null: no se sabe cuánto espacio hay; la proyección es teórica. */ espacio: number | null; /** Producción que alcanzan a cubrir los insumos. null: sin dato. */ insumos: number | null;
}
export type Limite = 'horas' | 'espacio' | 'insumos' | 'nada';
export const LIMITE: Record<Limite, string> = { horas: 'Las horas que quedan', espacio: 'El espacio en los silos', insumos: 'Los insumos', nada: 'No hay producción que proyectar' };
export interface Proyeccion { /** null: no quedan horas. */ requerido: number | null; /** Horas hasta llenar; null: no se llena o no se sabe. */ llenar: number | null; efectivas: number; cierre: number; falta: number | null; limita: Limite; teorica: boolean }

/** Horas desde ahora hasta que termina el día de planta, a las 03:00 del día siguiente en Bolivia. */
export const horasRestantes = (dia: string, ahora: string): number => Math.max(0, (Date.parse(`${dia}T07:00:00Z`) + 24 * HORA - Date.parse(ahora)) / HORA);
/** Kilos por hora que hacen falta para llegar. null: ya no queda tiempo. Con la meta cumplida es cero, nunca negativo. */
export const ritmoRequerido = (meta: number, hecho: number, horas: number): number | null => (horas > 0 ? Math.max(0, meta - hecho) / horas : null);

/** null: algún supuesto no es válido. */
export function proyectar(s: Supuestos, nominal: number | null = null): Proyeccion | null {
  const n = [s.hecho, s.horas, s.paradas, s.ritmo, s.envasado, ...[s.meta, s.espacio, s.insumos].filter((x): x is number => x !== null)];
  if (!n.every((x) => Number.isFinite(x) && x >= 0) || s.horas > 24 || s.paradas > s.horas || (nominal !== null && s.ritmo > nominal)) return null;
  const quedan = s.horas - s.paradas, neto = s.ritmo - s.envasado, llenar = s.espacio !== null && neto > 0 ? s.espacio / neto : null, alcanzan = s.insumos !== null && s.ritmo > 0 ? s.insumos / s.ritmo : null;
  const efectivas = Math.min(quedan, llenar ?? Infinity, alcanzan ?? Infinity), cierre = s.hecho + s.ritmo * efectivas, meta = s.meta && s.meta > 0 ? s.meta : null;
  const limita: Limite = !s.ritmo || !quedan ? 'nada' : alcanzan !== null && alcanzan <= Math.min(quedan, llenar ?? Infinity) && alcanzan < quedan ? 'insumos' : llenar !== null && llenar < quedan ? 'espacio' : 'horas';
  return { requerido: meta === null ? null : ritmoRequerido(meta, s.hecho, quedan), llenar, efectivas, cierre, falta: meta === null ? null : Math.max(0, meta - cierre), limita, teorica: s.espacio === null || s.insumos === null };
}
export const enHoras = (h: number): string => { const m = Math.round(h * 60); return `${Math.floor(m / 60)} h${m % 60 ? ` ${m % 60} min` : ''}`; };
/** Qué dice la proyección, en una frase. */
export function lectura(p: Proyeccion, s: Supuestos): string {
  if (!s.meta) return 'No hay una meta aprobada con la que comparar.';
  if (!p.falta) return 'La meta se alcanza si se cumplen estos supuestos.';
  return p.limita === 'nada' ? `Faltarían ${cifra(p.falta, 'kg')}: no quedan horas o ritmo para producir.` : `Faltarían ${cifra(p.falta, 'kg')}. Limita: ${LIMITE[p.limita].toLowerCase()}.`;
}
