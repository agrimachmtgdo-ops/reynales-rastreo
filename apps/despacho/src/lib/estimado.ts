/** Turnos · E3a: producción estimada de la harina integral por horas de extrusora (lo calcula estimado_turno). */
export interface ExtrusoraEstimada {
  id: string; nombre: string; capacidad_kg_h: number; turno_h: number; paradas_min: number; marcha_h: number; kg: number;
  /** Plan harina: horas por horómetro (si se leyó al cerrar) frente al horario − paradas. */
  horometro?: boolean; fuente?: 'horometro' | 'manual' | 'horario' | 'desconocido'; horario_h?: number; horometro_h?: number | null;
  /** Horas efectivas anotadas en el turno (a mano, o más adelante por el horómetro automático): mandan sobre el horario. */
  horas_efectivas?: number | null;
  /** Registro manual por máquina: hora de arranque y de parada, y quién las anotó. */
  arranque?: string | null; parada?: string | null; registrado_por?: string | null;
  horometro_apertura?: number | null; horometro_cierre?: number | null; diferencia_min?: number | null; potencia_kw?: number | null;
}

/** Plan harina: energía calculada del turno (energia_turno): potencia × horas de marcha × factor de carga. */
export interface EquipoEnergia { id: string; nombre: string; potencia_kw: number; marcha_h: number; fuente: 'horometro' | 'horario'; kwh: number }
export interface EnergiaTurno {
  turno_h: number; factor_carga: number; equipos: EquipoEnergia[]; kwh: number | null; equipos_sin_potencia: number; kwh_medidor: number | null;
}

/** Plan harina: aviso si el horómetro y el horario menos paradas difieren en más de 30 minutos. */
export const MINUTOS_AVISO_HOROMETRO = 30;
export function avisoHorometro(diferenciaMin: number | null | undefined): boolean {
  return diferenciaMin != null && Math.abs(diferenciaMin) > MINUTOS_AVISO_HOROMETRO;
}
export interface EstimadoTurno {
  aplica: boolean; desde?: string; hasta?: string; turno_h?: number; factor?: number; capacidad_linea_kg_h?: number | null;
  extrusoras?: ExtrusoraEstimada[]; total_kg?: number; aditivos_kg?: number; aditivos_pct?: number | null; aditivos_receta_pct?: number | null;
  rendimiento_teorico_kg_t?: number | null; materia_prima_kg?: number | null; his_ext_kg?: number | null; his_ext_saldo_kg?: number | null;
  /** HIS-EXT solo por registro: lo declarado y lo que falta declarar (null = cálculo anterior). */
  his_ext_registro?: { registrado_kg: number; pendiente_kg: number } | null;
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
  /** Plan harina: aditivos solo pesados; la receta es referencia (aviso si se aleja más de 3 puntos). */
  aditivos_fuera_receta?: boolean; con_horometro?: boolean;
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

/** Silo de un reparto en cascada (P4): cuánto entró a cada silo y en qué lote. */
export interface PartoSilo { silo: string; kg: number; lote?: string | null }

/**
 * P4 · regla de planta (13-dic-2026): los silos de harina se llenan solos en cascada. Siguiente silo cuando el que se
 * llena está lleno: el primero vacío en orden; si no hay vacío, el primero con lugar; si todos están llenos, ninguno.
 */
export function siloSiguiente(silos: SiloProducto[]): SiloProducto | null {
  const enUso = silos.find((s) => s.en_uso);
  const otros = [...silos].filter((s) => s !== enUso).sort((x, y) => x.codigo.localeCompare(y.codigo));
  const cap = (s: SiloProducto) => Number(s.capacidad_kg ?? 0);
  return otros.find((s) => Number(s.saldo_kg) <= 0.5)
    ?? otros.find((s) => cap(s) <= 0 || Number(s.saldo_kg) < cap(s))
    ?? null;
}

/** ¿Todos los silos de producto de la línea están llenos? (con capacidad cargada) */
export const silosLlenos = (silos: SiloProducto[]) =>
  silos.length > 0 && silos.every((s) => Number(s.capacidad_kg ?? 0) > 0 && Number(s.saldo_kg) >= Number(s.capacidad_kg));

/** Respuesta del asiento al cerrar un turno de harina (asentar_estimado_turno): reparto en cascada y aviso de llenos. */
export interface AsientoCierre {
  silo?: string; capacidad_kg?: number | null; saldo_silo_kg?: number; silo_siguiente?: string | null;
  sobre_capacidad?: boolean; todos_llenos?: boolean; llenando?: string | null; reparto?: PartoSilo[];
}

/** «EX-01 → EX-02» (orden en que se llenaron los silos del turno). */
export const textoCascada = (reparto: PartoSilo[] | null | undefined) => (reparto ?? []).map((r) => r.silo).join(' → ');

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

/** Harina · lote granel de un silo de producto (envasado desde silo). */
export interface LoteSilo { id: string; codigo: string; fecha_produccion: string; saldo_kg: number }

/** Lo que saldría de cada lote del silo, del más antiguo al más nuevo, y lo que falta (iría como ajuste). */
export function repartoFifo(lotes: LoteSilo[], kg: number): { partes: { codigo: string; fecha: string; kg: number }[]; falta: number } {
  let resta = kg;
  const partes: { codigo: string; fecha: string; kg: number }[] = [];
  for (const l of lotes) {
    if (resta <= 0) break;
    const sale = Math.min(l.saldo_kg, resta);
    if (sale <= 0) continue;
    partes.push({ codigo: l.codigo, fecha: l.fecha_produccion, kg: sale });
    resta -= sale;
  }
  return { partes, falta: Math.max(0, Math.round(resta * 10) / 10) };
}
