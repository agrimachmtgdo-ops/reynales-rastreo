/** Turnos · E3a: producción estimada de la harina integral por horas de extrusora (lo calcula estimado_turno). */
export interface ExtrusoraEstimada { id: string; nombre: string; capacidad_kg_h: number; turno_h: number; paradas_min: number; marcha_h: number; kg: number }
export interface EstimadoTurno {
  aplica: boolean; desde?: string; hasta?: string; turno_h?: number; factor?: number; capacidad_linea_kg_h?: number | null;
  extrusoras?: ExtrusoraEstimada[]; total_kg?: number; aditivos_kg?: number; aditivos_pct?: number | null; aditivos_receta_pct?: number | null;
  rendimiento_teorico_kg_t?: number | null; materia_prima_kg?: number | null; his_ext_kg?: number | null; his_ext_saldo_kg?: number | null;
  soya_kg?: number | null; consumo_registrado_kg?: number; envasado_kg?: number;
}

/** «11,3 h» */
export const horasCortas = (h: number) => `${Number(h).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h`;
/** «1 h 30 min», «40 min» */
export function minutosTexto(m: number): string {
  const v = Math.round(Number(m));
  if (v < 60) return `${v} min`;
  return `${Math.floor(v / 60)} h${v % 60 ? ` ${v % 60} min` : ''}`;
}
/** ¿Los aditivos pesados se apartan de la receta en más de 1 punto? */
export const aditivosFuera = (e: EstimadoTurno) =>
  e.aditivos_pct != null && e.aditivos_receta_pct != null && Math.abs(Number(e.aditivos_pct) - Number(e.aditivos_receta_pct)) > 1;
