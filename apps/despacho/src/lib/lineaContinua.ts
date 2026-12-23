/** Extrusión continua: la fórmula es de la línea, los ingredientes se registran con peso conocido y la soya se estima. */
export interface IngredienteFormula { producto_id: string; nombre: string; pct: number; estimado: boolean; kg: number; pct_ejecutado: number | null; fuera: boolean }
export interface PeriodoFormula {
  id: string; version_id: string; codigo: string; nombre: string; version: number; desde: string; hasta: string | null; motivo: string | null; registrado_por?: string | null;
  produccion_estimada_kg: number; mezcla_estimada_kg: number; incorporado_kg: number; soya_estimada_kg: number;
  ingredientes: IngredienteFormula[] | null; fuera_de_formula: { nombre: string; kg: number }[];
}
export interface Presentacion { id: string; tipo: TipoPresentacion; nombre: string; kg_unidad: number; rapidas: number[] }
export interface BolsaDisponible { id: string; codigo: string; contenido: Contenido; saldo_kg: number; aptitud: Aptitud; lote: string }
export interface IngredienteTurno {
  producto_id: string; nombre: string; clase: string; pct: number | null; en_formula: boolean; kg: number; registros: number; pct_ejecutado: number | null; sin_uso: string | null;
  disponible_kg: number; bloqueado_kg: number; lotes: { id: string; codigo: string; silo: string; silo_id: string; saldo_kg: number }[];
  presentaciones: Presentacion[]; big_bags: BolsaDisponible[];
}
export interface RegistroIngrediente {
  evento_id: string; hora: string; registrado_en: string; ingrediente: string; producto_id: string; kg: number; presentacion: TipoPresentacion; kg_unidad: number | null; unidades: number | null;
  metodo: Metodo; responsable: string; ubicacion: string; lotes: string | null; big_bag: string | null; nota: string | null; anulado_en: string | null; motivo_anulacion: string | null; corrige: string | null;
}
export interface SiloOpcion { id: string; codigo: string; saldo_kg: number; actual: boolean; capacidad_kg?: number | null }
export interface LineaTurno {
  activo: boolean; estado?: string; admite?: boolean; produccion_kg?: number; mezcla_kg?: number; incorporado_kg?: number;
  rendimiento?: { rendimiento_pct?: number; version?: number } | null;
  extrusoras?: { id: string; nombre: string; marcha_h: number; kg: number; paradas_min: number; fuente?: string }[];
  soya?: { nombre: string; kg: number; pct: number | null; origenes: { silo: string; parte_pct: number; desde: string }[]; opciones: SiloOpcion[] };
  destino?: { actual: string | null; opciones: SiloOpcion[]; residual: { silo: string; lote: string; kg: number }[]; tramos: { silo: string; desde: string; hasta: string | null }[] };
  formula?: PeriodoFormula | null; periodos?: PeriodoFormula[]; formulas?: { version_id: string; codigo: string; nombre: string; version: number }[];
  ingredientes?: IngredienteTurno[]; registros?: RegistroIngrediente[]; avisos?: string[];
}
export interface BalanceExtrusion {
  activo: boolean; inicial_kg: number | null; final_kg: number | null; soya_estimada_kg: number; soya_registrada_kg: number; aditivos_kg: number; his_ext_kg: number; incorporado_kg: number;
  produccion_kg: number; mermas_kg: number; prevista_por_rendimiento_kg: number; rendimiento_pct: number; nota: string; periodos: PeriodoFormula[];
}
export interface TrazaMezcla {
  entradas: { lote_id: string; lote: string; producto: string; ubicacion: string | null; kg: number; estimado: boolean; proveedor: string | null }[];
  silos: { silo: string; lote: string; lote_id: string; kg: number; residual_kg: number }[];
  envasados: { lote: string; lote_id: string; desde: string; kg: number }[]; despachos: unknown[];
}
export type TipoPresentacion = 'saco' | 'balde' | 'big_bag' | 'kg';
export type Metodo = 'pesado' | 'peso_conocido' | 'estimado';
export type Contenido = 'grano_partido' | 'rechazo_electronico' | 'mezcla';
export type Aptitud = 'pendiente' | 'apto' | 'no_apto';

export const PRESENTACION: Record<TipoPresentacion, string> = { saco: 'Saco', balde: 'Balde', big_bag: 'Big bag', kg: 'Kilogramos' };
export const METODO: Record<Metodo, string> = { pesado: 'Pesado', peso_conocido: 'Peso conocido', estimado: 'Estimado' };
export const CONTENIDO: Record<Contenido, string> = { grano_partido: 'Grano partido', rechazo_electronico: 'Rechazo electrónico', mezcla: 'Partido y rechazo mezclados' };
export const APTITUD: Record<Aptitud, { texto: string; clase: string }> = {
  pendiente: { texto: 'Aptitud pendiente', clase: 'oro' }, apto: { texto: 'Apto', clase: 'verde' }, no_apto: { texto: 'No apto', clase: 'rojo' },
};
export const kgN = (n: number | null | undefined, dec = 1) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: dec })} kg`);
export const pctN = (n: number | null | undefined, dec = 1) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: dec })} %`);
export const horaBo = (iso: string) => new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });

/** Desvío frente a la fórmula, en puntos. Sin mezcla estimada todavía no hay desvío. */
export function desvioPuntos(objetivo: number | null, ejecutado: number | null): number | null {
  return objetivo == null || ejecutado == null ? null : Math.round((ejecutado - objetivo) * 10) / 10;
}
/** «4 × Saco 50 kg», «600 kg del big bag …», «120 kg». */
export function cantidadTexto(r: Pick<RegistroIngrediente, 'presentacion' | 'unidades' | 'kg_unidad' | 'kg' | 'big_bag'>): string {
  if (r.presentacion === 'big_bag' && r.big_bag) return `del big bag ${r.big_bag}`;
  if (r.presentacion !== 'kg' && r.unidades != null && r.kg_unidad != null) return `${Number(r.unidades).toLocaleString('es-BO')} × ${PRESENTACION[r.presentacion].toLowerCase()} de ${kgN(r.kg_unidad)}`;
  return 'por kilogramos';
}
/** Suma de los porcentajes de una fórmula en edición, sin errores de coma flotante. */
export const sumaPct = (v: (number | null)[]) => Math.round(v.reduce<number>((s, x) => s + (x ?? 0), 0) * 100) / 100;
/** Soya estimada: producción ÷ rendimiento − ingredientes registrados. Negativa = se registró de más. */
export const soyaEstimada = (produccionKg: number, rendimientoPct: number, ingredientesKg: number) => Math.round((produccionKg / (rendimientoPct / 100) - ingredientesKg) * 10) / 10;
