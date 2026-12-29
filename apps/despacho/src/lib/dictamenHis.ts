/** Un subproducto nace «liberado» sin que nadie lo revise: eso no es un dictamen. Aquí se dice siempre cuál de los dos es. */
export interface LoteHis {
  lote_id?: string; lote: string; silo: string | null; estado: string; saldo_kg?: number; kg?: number; dictamen: 'calidad' | 'persona' | 'recepcion' | 'automatica' | 'no_liberado'; por?: string | null; en?: string | null;
  /** Calidad decidió después de que el turno lo usó. */ posterior?: boolean;
  /** Desde cuándo estaba en el silo y los respaldos con que se aceptó (20280819000100). */ ingreso_en?: string; respaldos?: string[];
}
const ESTADO: Record<string, string> = { en_analisis: 'En análisis', retenido: 'Retenido', en_produccion: 'En producción', en_reproceso: 'En reproceso', rechazado: 'Rechazado' };
export function dictamenHis(l: Pick<LoteHis, 'dictamen'> & Partial<LoteHis>): { texto: string; corto: string; clase: 'verde' | 'oro' | 'rojo' } {
  if (l.dictamen === 'calidad') return l.posterior ? { texto: 'Dictamen de Calidad posterior a su uso', corto: 'dictamen posterior', clase: 'oro' } : { texto: 'Liberado por Calidad', corto: 'con dictamen de Calidad', clase: 'verde' };
  if (l.dictamen === 'persona') return { texto: 'Liberado sin dictamen de Calidad', corto: 'liberado sin dictamen', clase: 'oro' };
  if (l.dictamen === 'recepcion') return { texto: 'Aceptado al recibir', corto: 'aceptado al recibir', clase: 'verde' };
  if (l.dictamen === 'no_liberado') return { texto: ESTADO[l.estado ?? ''] ?? 'Sin liberar', corto: 'sin liberar', clase: 'rojo' };
  return { texto: 'Liberado por el sistema, sin dictamen de Calidad', corto: 'sin dictamen de Calidad', clase: 'oro' };
}
/** Lotes que se usaron o se usarían sin que una persona de Calidad los haya revisado antes. */
export const sinDictamen = (ls: LoteHis[] | null | undefined) => (ls ?? []).filter((l) => l.dictamen === 'automatica' || l.dictamen === 'persona' || l.dictamen === 'no_liberado' || l.posterior);
