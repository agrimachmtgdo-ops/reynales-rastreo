/**
 * Turnos · E1: Cierre del día (diseño Subframe «Cierre diario D1»). En una línea con registro «por día»
 * (Soya para leche) los turnos registran lo envasado; el jefe de día registra las mermas del día y la salida
 * de soya se calcula sola (envasado + descarte + HIS-EXT) y se reparte a los turnos según lo envasado.
 */
export type RegistroConsumo = 'turno' | 'dia';

export interface LineaCierre {
  id: string; nombre: string; registro_consumo?: RegistroConsumo | null; cierre_dia_desde?: string | null;
  /** E3a: «estimado» = producción por horas de extrusora y materia prima por receta (Harina integral). */
  registro_produccion?: 'pesado' | 'estimado' | null;
}

/** J3: cuánto del peso del día tocó a cada turno (y su cantidad en el borrador). */
export interface RepartoMerma { turno_id: string; kg: number; cantidad?: number | null }
export interface MermaCierre {
  motivo_id: string; motivo: string; destino: string; kg: number;
  reparto_por?: 'borrador' | 'envasado' | null; reparto?: RepartoMerma[] | null; unidad?: 'big_bag' | 'bolsa' | null;
}
export interface TurnoCierre { turno_id: string; nombre: string | null; envasado_kg: number; parte_pct: number }
export interface LoteCierre { lote_id: string; codigo: string; kg: number }

export interface CierreDia {
  id: string; linea_id: string; fecha: string; estado: 'registrado' | 'aprobado' | 'anulado';
  silo_id: string; jefe_id: string; envasado_kg: number; descarte_kg: number; his_ext_kg: number; reproceso_kg: number;
  salida_kg: number; mermas: MermaCierre[]; turnos: TurnoCierre[]; lotes: LoteCierre[]; novedades: string | null;
  registrado_por: string | null; registrado_en: string; aprobado_en: string | null; motivo_aprobacion: string | null;
  anulado_en: string | null; motivo_anulacion: string | null;
  /** Fase 1: soya medida (tolva o nivel del silo) y lo que ningún registro explica. Nulos si no se midió. */
  consumo_medido_kg?: number | null; consumo_fuente?: string | null; consumo_nota?: string | null; merma_no_explicada_kg?: number | null;
  /** J3: quién pesó las mermas del día y cuándo; si pesó y registró la misma persona, aprueba gerencia o el administrador. */
  pesado_en?: string | null; misma_persona_pesaje?: boolean | null; reparto_por?: 'borrador' | 'envasado' | null;
  pesador?: { nombre: string } | null;
  silo?: { codigo: string } | null; jefe?: { nombre: string } | null;
  registrador?: { nombre: string } | null; aprobador?: { nombre: string } | null;
}

export const SELECT_CIERRE = 'id, linea_id, fecha, estado, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg, reproceso_kg, salida_kg, consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg, mermas, turnos, lotes, novedades, pesado_en, misma_persona_pesaje, reparto_por, pesador:trabajadores!cierres_dia_planta_pesado_por_fkey(nombre), registrado_por, registrado_en, aprobado_en, motivo_aprobacion, anulado_en, motivo_anulacion, silo:silos(codigo), jefe:jefes_turno(nombre), registrador:usuarios!cierres_dia_planta_registrado_por_fkey(nombre), aprobador:usuarios!cierres_dia_planta_aprobado_por_fkey(nombre)';

/** ¿Esa fecha de esa línea se cierra por día? (misma regla que linea_cierre_dia en la base). */
export function cierraPorDia(l: Pick<LineaCierre, 'registro_consumo' | 'cierre_dia_desde'> | null | undefined, fecha: string): boolean {
  return !!l && l.registro_consumo === 'dia' && !!l.cierre_dia_desde && fecha >= l.cierre_dia_desde;
}

/** Hasta cuándo se espera el cierre: las 12:00 del día siguiente (hora de La Paz). */
export function cierreAtrasado(fecha: string, ahora = new Date()): boolean {
  const limite = Date.parse(`${fecha}T12:00:00-04:00`) + 24 * 3_600_000;
  return ahora.getTime() > limite;
}

export const pct = (parte: number, total: number) => (total > 0 ? Math.round((parte * 1000) / total) / 10 : null);

/** Grupo de un motivo de merma en el cierre (como en M1–M3): descarte = pérdida; his_ext/partido = aprovechado. */
export function grupoMerma(destino: string | null | undefined): 'descarte' | 'his_ext' | 'reproceso' {
  if (destino === 'reproceso') return 'reproceso';
  if (destino === 'his_ext' || destino === 'partido' || destino === 'harina') return 'his_ext';
  return 'descarte';
}

/**
 * Auditoría de producción · Fase 2 (opción A, aprobada por Ronald el 17-dic): la soya que sale del silo sigue siendo
 * lo envasado + las mermas anotadas, y el cierre avisa cuando el rendimiento del día (envasado ÷ soya que salió)
 * queda por debajo del rendimiento de la línea (Catálogos › Planta › Líneas; 98 % en Soya para leche).
 * Devuelve null si no hay salida, si la línea no tiene rendimiento o si el día llega al rendimiento.
 */
export function avisoRendimiento(envasadoKg: number, salidaKg: number, planPct: number | null | undefined): { pct: number; plan: number; faltaKg: number } | null {
  const plan = planPct == null ? NaN : Number(planPct);
  if (!(salidaKg > 0) || !Number.isFinite(plan) || plan <= 0) return null;
  const real = Math.round((envasadoKg * 1000) / salidaKg) / 10;
  if (real >= plan) return null;
  // Kilos que se habrían envasado con el rendimiento de la línea, menos lo envasado.
  return { pct: real, plan, faltaKg: Math.round(((salidaKg * plan) / 100 - envasadoKg) * 10) / 10 };
}
