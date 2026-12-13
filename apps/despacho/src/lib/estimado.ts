/** Turnos · E3a: producción estimada de la harina integral por horas de extrusora (lo calcula estimado_turno). */
export interface ExtrusoraEstimada { id: string; nombre: string; capacidad_kg_h: number; turno_h: number; paradas_min: number; marcha_h: number; kg: number }
export interface EstimadoTurno {
  aplica: boolean; desde?: string; hasta?: string; turno_h?: number; factor?: number; capacidad_linea_kg_h?: number | null;
  extrusoras?: ExtrusoraEstimada[]; total_kg?: number; aditivos_kg?: number; aditivos_pct?: number | null; aditivos_receta_pct?: number | null;
  rendimiento_teorico_kg_t?: number | null; materia_prima_kg?: number | null; his_ext_kg?: number | null; his_ext_saldo_kg?: number | null;
  soya_kg?: number | null; consumo_registrado_kg?: number; envasado_kg?: number;
  /** E3b: estado del turno, silo que se está llenando y lo asentado al cerrar (null = todavía nada). */
  base_kg?: number; estado_turno?: string;
  silo_llenado?: { id: string; codigo: string; nombre: string | null } | null;
  asiento?: AsientoEstimado | null;
  /** E3 (M1): horario del turno, apertura real y hora de marcha anotada (null = desde el inicio del horario). */
  inicio_horario?: string; abierto_en?: string | null; marcha_desde?: string | null; abierto_tarde?: boolean;
  /** E3 (M2): aditivos que pide la receta, los que faltó pesar (se descuentan del almacén) y su silo. */
  aditivos_receta_kg?: number | null; aditivos_por_receta_kg?: number | null;
  silo_aditivos?: string | null;
}

/** E3b: lo que el cierre del turno asentó en el stock. */
export interface AsientoEstimado {
  llenado_kg: number | null; silo: string | null; lote: string | null; faltante_kg: number;
  consumos: { silo: string; clase: 'materia_prima' | 'subproducto' | 'aditivo'; kg: number }[];
  /** E3 (M2): aditivos descontados por receta. */
  aditivos_kg?: number | null;
}

/** E3b: silo de producto de la línea (silos_producto_linea). */
export interface SiloProducto {
  id: string; codigo: string; nombre: string | null; capacidad_kg: number | null; en_uso: boolean; saldo_kg: number;
  lotes: { codigo: string; saldo_kg: number }[]; envasado_24h_kg: number;
}

/** E3b: estimado al llenar frente a envasado real de un silo de producto (estimado_real_silo). */
export interface EstimadoReal {
  desde: string | null; hasta: string | null; llenados: number; horas_extrusora: number; estimado_kg: number; real_kg: number;
  diferencia_kg: number; diferencia_pct: number | null; kg_por_hora: number | null; factor_propuesto: number | null;
}

/** E1 (prueba de punta a punta): el silo en uso pasa su capacidad → el silo sugerido es el de menos harina entre los otros. */
export function siloSiguiente(silos: SiloProducto[]): SiloProducto | null {
  const enUso = silos.find((s) => s.en_uso);
  const cap = Number(enUso?.capacidad_kg ?? 0);
  if (!enUso || cap <= 0 || Number(enUso.saldo_kg) <= cap) return null;
  return [...silos].filter((s) => !s.en_uso).sort((x, y) => Number(x.saldo_kg) - Number(y.saldo_kg) || x.codigo.localeCompare(y.codigo))[0] ?? null;
}

/** Respuesta del asiento al cerrar un turno de harina (asentar_estimado_turno): aviso de silo lleno. */
export interface AsientoCierre { silo?: string; capacidad_kg?: number | null; saldo_silo_kg?: number; silo_siguiente?: string | null; sobre_capacidad?: boolean }

/** «Llenando», «Envasando», «Con harina» o «Vacío». */
export function estadoSilo(s: SiloProducto): { texto: string; clase: string } {
  if (s.en_uso) return { texto: 'llenando', clase: 'oro' };
  if (Number(s.saldo_kg) <= 0) return { texto: 'vacío', clase: 'gris' };
  if (Number(s.envasado_24h_kg) > 0) return { texto: 'envasando', clase: 'verde' };
  return { texto: 'con harina', clase: 'verde' };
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
