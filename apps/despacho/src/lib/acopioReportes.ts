/**
 * Fase 1 · E · Reportes del acopio de maní: filtros, filas del detalle y resumen.
 *
 * La base arma todo (migración 20271205000100): cada reporte_acopio_* devuelve su detalle completo en una sola llamada
 * (un arreglo jsonb, con tope de filas) y resumen_reporte_acopio() calcula las agrupaciones, promedios ponderados y
 * totales sobre todas las filas, con las primeras filas del detalle (lo que muestra la pantalla). Aquí se leen y se
 * normalizan; las cifras las prueba supabase/tests/439_acopio_reportes_encendido.sql con cuentas hechas a mano, y la
 * forma del Excel y del CSV apps/despacho/pruebas/acopioReportes.test.ts.
 */
import { REPORTES_ACOPIO, type ReporteAcopio } from './acopioPermisos.ts';

export type { ReporteAcopio } from './acopioPermisos.ts';

export const REPORTES: Record<ReporteAcopio, { titulo: string; bajada: string }> = {
  recepcion: { titulo: 'Acopio por período', bajada: 'Kg netos recibidos por día, semana, comunidad o zona, municipio o productor, y por calibre (de los microlotes). Con un calibre elegido se suman los kg de los microlotes de ese calibre. Las boletas anuladas no suman.' },
  calidad: { titulo: 'Calidad promedio', bajada: 'Promedio de cada rubro de la muestra ponderado por kg, por productor y por comunidad o zona. Cada microlote vale con su análisis o, si no tiene, con el de su boleta.' },
  microlotes: { titulo: 'Microlotes y aflatoxina', bajada: 'Microlotes por estado, con el resultado de aflatoxina que manda, el límite de su destino y dónde están los retenidos.' },
  liquidaciones: { titulo: 'Liquidaciones', bajada: 'Liquidaciones por período y estado, una fila por microlote con calidad, precio, descuentos e importe (columnas del libro de liquidaciones).' },
  saldos: { titulo: 'Saldos a pagar', bajada: 'Lo que se debe a cada productor a hoy, con antigüedad y vencimientos de la semana, y los anticipos a favor de la empresa.' },
  pagos: { titulo: 'Pagos a productores', bajada: 'Pagos y anticipos por período y medio, con lo aplicado a cada liquidación. Los anulados no suman.' },
};

export type Agrupacion = 'dia' | 'semana' | 'zona' | 'municipio' | 'productor';
export const AGRUPACIONES: Record<Agrupacion, string> = {
  dia: 'Por día', semana: 'Por semana', zona: 'Por comunidad o zona', municipio: 'Por municipio', productor: 'Por productor',
};

export type FiltrosAcopio = {
  reporte: ReporteAcopio; desde: string; hasta: string; productor: string | null; zona: string | null; calibre: string | null; agrupar: Agrupacion;
};

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
/** «2026-12-13» y que exista (2026-02-31 no): ida y vuelta por Date. */
export const fechaValida = (s: string) => {
  if (!FECHA.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DIA = 86_400_000;
export const MAX_DIAS_REPORTE = 800;

/** Fecha ISO más (o menos) n días. */
export const sumarDias = (fecha: string, n: number) => new Date(Date.parse(`${fecha}T00:00:00Z`) + n * DIA).toISOString().slice(0, 10);
/** Días de a hasta b (b − a). */
export const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / DIA);
/** Lunes de la semana de una fecha (semana de lunes a domingo). */
export function lunesDeFecha(fecha: string): string {
  const d = new Date(`${fecha}T00:00:00Z`).getUTCDay(); // 0 = domingo
  return sumarDias(fecha, d === 0 ? -6 : 1 - d);
}
/** «13/12/2026». */
export const fechaTexto = (iso: string | null | undefined) => (iso ? iso.slice(0, 10).split('-').reverse().join('/') : '');

/** Atajos de período: hoy, últimos 7 días, últimos 30 días y el año en curso (la campaña). */
export const PERIODOS_REPORTE: { id: string; titulo: string; desde: (hoy: string) => string }[] = [
  { id: 'hoy', titulo: 'Hoy', desde: (h) => h },
  { id: '7', titulo: '7 días', desde: (h) => sumarDias(h, -6) },
  { id: '30', titulo: '30 días', desde: (h) => sumarDias(h, -29) },
  { id: 'ano', titulo: 'Este año', desde: (h) => `${h.slice(0, 4)}-01-01` },
];

/**
 * Filtros desde la dirección de la página o del Excel. Reporte: el pedido si lo puede ver; si no, el primero que puede
 * ver. Fechas: por defecto los últimos 30 días; desde ≤ hasta (se cambian de lugar) y como mucho 800 días.
 */
export function leerFiltrosAcopio(p: Record<string, string | string[] | undefined>, hoy: string, permitidos: ReporteAcopio[]): FiltrosAcopio {
  const uno = (k: string) => { const v = p[k]; return (Array.isArray(v) ? v[0] : v)?.trim() ?? ''; };
  const pedido = uno('reporte') as ReporteAcopio;
  const reporte = permitidos.includes(pedido) ? pedido : permitidos[0] ?? 'recepcion';
  let hasta = fechaValida(uno('hasta')) ? uno('hasta') : hoy;
  let desde = fechaValida(uno('desde')) ? uno('desde') : sumarDias(hasta, -29);
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  if (diasEntre(desde, hasta) > MAX_DIAS_REPORTE) desde = sumarDias(hasta, -MAX_DIAS_REPORTE);
  const agrupar = (uno('agrupar') in AGRUPACIONES ? uno('agrupar') : 'dia') as Agrupacion;
  const zona = uno('zona').replace(/\s+/g, ' ').slice(0, 80);
  return {
    reporte, desde, hasta,
    productor: UUID.test(uno('productor')) ? uno('productor') : null,
    zona: zona || null,
    calibre: UUID.test(uno('calibre')) ? uno('calibre') : null,
    agrupar,
  };
}

/** La dirección con estos filtros (para los enlaces de la página, el Excel y el CSV). */
export function consultaFiltros(f: FiltrosAcopio, cambios: Partial<FiltrosAcopio> = {}): string {
  const g = { ...f, ...cambios };
  const q = new URLSearchParams({ reporte: g.reporte, desde: g.desde, hasta: g.hasta });
  if (g.productor) q.set('productor', g.productor);
  if (g.zona) q.set('zona', g.zona);
  if (g.calibre) q.set('calibre', g.calibre);
  if (g.agrupar !== 'dia') q.set('agrupar', g.agrupar);
  return q.toString();
}

export { REPORTES_ACOPIO };

// ---------------------------------------------------------------------------
// Filas que devuelve la base
// ---------------------------------------------------------------------------
type DeProductor = { proveedor_id: string; productor: string; codigo_productor: string; zona: string | null; municipio: string | null };

export type FilaRecepcion = DeProductor & {
  boleta_id: string; numero: number; fecha: string; sacos: number; bruto_kg: number; tara_kg: number; neto_kg: number;
  kg_microlotes: number; microlotes: number; calibres: string | null; anulada: boolean;
};
export type FilaMicrolote = DeProductor & {
  microlote_id: string; codigo: string; boleta_numero: number; fecha: string; calibre: string | null; kg: number; estado: string;
  requiere_laboratorio: boolean; ubicacion: string | null; destino: string | null; aflatoxina_ppb: number | null; aflatoxina_b1_ppb: number | null;
  limite_ppb: number | null; dictamen: string | null; resultado_fecha: string | null; laboratorio: string | null; certificado: string | null;
  resultados: number; muestra: number;
};
export type FilaCalidad = DeProductor & {
  boleta_id: string; boleta_numero: number; fecha: string; microlote_id: string | null; microlote: string | null; analisis_id: string; calibre: string | null;
  kg: number; origen: 'microlote' | 'boleta'; rubro: string; nombre: string; unidad: string; valor: number; orden: number;
};
/**
 * Un descuento de una línea, como lo guardó el cálculo. Las líneas de antes de 20271209000100 no traen forma (monto por kg)
 * ni pct_aplicado / kg_descontados.
 */
export type DescuentoFila = {
  regla: string; nombre: string; rubro: string; valor: number; umbral: number; monto_kg: number; moneda: string; aplica: boolean;
  forma?: 'monto_kg' | 'pct_kg_por_punto'; pct_por_punto?: number; pct_aplicado?: number; kg_descontados?: number; exento?: boolean; origen?: string;
};
export type FilaLiquidacion = DeProductor & {
  liquidacion_id: string; numero: number; fecha: string; estado: string; documento: string | null; moneda: string; tipo_cambio: number;
  tipo_cambio_fuente: string; total: number; aprobado_en: string | null; anulada_motivo: string | null; avisos: number; orden: number;
  microlote: string; boleta_numero: number; boleta_fecha: string; kg: number; estado_microlote: string; clase_declarada: string | null;
  clase_liquidada: string | null; reclasificacion: string; conteo: number | null; precio_kg: number | null; precio_moneda: string | null;
  pactado: boolean; tramos: number; valores: Record<string, number>; descuentos: DescuentoFila[]; importe_bruto: number; importe: number;
};
export type FilaPago = DeProductor & {
  pago_id: string; numero: number; tipo: string; fecha: string; moneda: string; monto_cts: number; medio: string; referencia: string | null;
  tipo_cambio: number | null; aplicado_cts: number; disponible_cts: number; liquidaciones: string | null; anulado: boolean;
  anulado_motivo: string | null; observaciones: string | null;
};
export type FilaSaldo = DeProductor & {
  tipo: 'cuenta' | 'a_favor'; id: string; numero: number; fecha: string; aprobada: string | null; vence_el: string | null; moneda: string;
  monto_cts: number; saldo_cts: number; dias_antiguedad: number; dias_vencida: number | null; avisos: string | null;
};

const num = (v: unknown) => (v == null || v === '' ? 0 : Number(v));
const r2 = (n: number) => Math.round(n * 100) / 100;
const numONull = (v: unknown) => (v == null || v === '' ? null : Number(v));

/** Convierte los numeric de la base (llegan como texto) a números. */
export function normalizarFilas<T>(reporte: ReporteAcopio, filas: unknown[]): T[] {
  const nums: Record<ReporteAcopio, string[]> = {
    recepcion: ['numero', 'sacos', 'bruto_kg', 'tara_kg', 'neto_kg', 'kg_microlotes', 'microlotes'],
    microlotes: ['boleta_numero', 'kg', 'resultados', 'muestra'],
    calidad: ['boleta_numero', 'kg', 'valor', 'orden'],
    liquidaciones: ['numero', 'tipo_cambio', 'total', 'avisos', 'orden', 'boleta_numero', 'kg', 'tramos', 'importe_bruto', 'importe'],
    pagos: ['numero', 'monto_cts', 'aplicado_cts', 'disponible_cts'],
    saldos: ['numero', 'monto_cts', 'saldo_cts', 'dias_antiguedad'],
  };
  const nulos: Record<ReporteAcopio, string[]> = {
    recepcion: [], calidad: [],
    microlotes: ['aflatoxina_ppb', 'aflatoxina_b1_ppb', 'limite_ppb'],
    liquidaciones: ['conteo', 'precio_kg'],
    pagos: ['tipo_cambio'],
    saldos: ['dias_vencida'],
  };
  return (filas as Record<string, unknown>[]).map((f) => {
    const g: Record<string, unknown> = { ...f };
    for (const k of nums[reporte]) g[k] = num(f[k]);
    for (const k of nulos[reporte]) g[k] = numONull(f[k]);
    if (reporte === 'liquidaciones') {
      const v = (f.valores ?? {}) as Record<string, unknown>;
      g.valores = Object.fromEntries(Object.entries(v).filter(([, x]) => x != null && x !== '').map(([k, x]) => [k, Number(x)]));
      g.descuentos = ((f.descuentos ?? []) as Record<string, unknown>[]).map((d) => ({
        ...d, valor: num(d.valor), umbral: num(d.umbral), monto_kg: num(d.monto_kg), aplica: d.aplica === true,
        forma: d.forma === 'pct_kg_por_punto' ? 'pct_kg_por_punto' : 'monto_kg', pct_por_punto: num(d.pct_por_punto),
        pct_aplicado: num(d.pct_aplicado), kg_descontados: num(d.kg_descontados), exento: d.exento === true,
      }));
    }
    return g as T;
  });
}

// ---------------------------------------------------------------------------
// Resumen de cada reporte (resumen_reporte_acopio en la base)
// ---------------------------------------------------------------------------
export type GrupoRecepcion = { clave: string; etiqueta: string; boletas: number; productores: number; sacos: number; kg: number; pct: number };
export type ResumenRecepcion = {
  total_filas: number;
  /** neto = neto de las boletas; microlotes = kg de los microlotes del calibre elegido (el neto mezcla calibres). */
  base_kg: 'neto' | 'microlotes';
  totales: { boletas: number; anuladas: number; productores: number; sacos: number; bruto_kg: number; tara_kg: number; neto_kg: number; kg: number };
  grupos: GrupoRecepcion[];
  por_calibre: { calibre: string; microlotes: number; kg: number; pct: number }[];
};
export type Rubro = { rubro: string; nombre: string; unidad: string; orden: number };
export type GrupoCalidad = { clave: string; etiqueta: string; analisis: number; kg: number; valores: Record<string, number | null> };
export type ResumenCalidad = { total_filas: number; rubros: Rubro[]; por_productor: GrupoCalidad[]; por_zona: GrupoCalidad[]; total: GrupoCalidad };
export type ResumenMicrolotes = { total_filas: number; por_estado: { estado: string; microlotes: number; kg: number }[]; retenidos: FilaMicrolote[]; total_retenidos: number };
export type ResumenLiquidaciones = { total_filas: number; totales: { estado: string; moneda: string; liquidaciones: number; kg: number; bruto: number; importe: number }[] };
export type AntiguedadMoneda = {
  moneda: string; tramos: { id: string; cuentas: number; saldo_cts: number }[]; por_pagar_cts: number; a_favor_cts: number; neto_cts: number;
  vencido_cts: number; vence_semana_cts: number; vencidas: number; vencen_semana: number;
};
export type SaldoProductorFila = {
  proveedor_id: string; productor: string; codigo: string; zona: string | null; moneda: string; cuentas: number; por_pagar_cts: number;
  a_favor_cts: number; neto_cts: number; vencido_cts: number; vence_semana_cts: number; mas_antigua: number | null;
};
export type ResumenSaldos = { total_filas: number; por_moneda: AntiguedadMoneda[]; por_productor: SaldoProductorFila[] };
export type ResumenPagos = {
  total_filas: number;
  por_medio: { medio: string; moneda: string; pagos: number; anticipos: number; monto_cts: number; aplicado_cts: number; disponible_cts: number }[];
};

/** El resumen y las filas de un reporte, tal como los arma la pantalla o el Excel. completo = filas trae todo el detalle. */
export type DatosReporte = { completo: boolean; totalFilas: number } & (
  | { reporte: 'recepcion'; resumen: ResumenRecepcion; filas: FilaRecepcion[] }
  | { reporte: 'calidad'; resumen: ResumenCalidad; filas: FilaCalidad[] }
  | { reporte: 'microlotes'; resumen: ResumenMicrolotes; filas: FilaMicrolote[] }
  | { reporte: 'liquidaciones'; resumen: ResumenLiquidaciones; filas: FilaLiquidacion[] }
  | { reporte: 'saldos'; resumen: ResumenSaldos; filas: FilaSaldo[] }
  | { reporte: 'pagos'; resumen: ResumenPagos; filas: FilaPago[] });

const lista = <T>(v: unknown) => (Array.isArray(v) ? v : []) as T[];

/**
 * El jsonb de resumen_reporte_acopio() como DatosReporte. filasCompletas: el detalle completo (reporte_acopio_*, para el
 * Excel); sin él, las primeras filas que trae el resumen (la pantalla).
 */
export function leerResumen(reporte: ReporteAcopio, v: unknown, filasCompletas?: unknown[]): DatosReporte {
  const j = (v ?? {}) as Record<string, unknown>;
  const filas = normalizarFilas<never>(reporte, filasCompletas ?? lista(j.filas));
  const totalFilas = filasCompletas ? filasCompletas.length : num(j.total_filas);
  const base = { completo: !!filasCompletas, totalFilas, filas };
  switch (reporte) {
    case 'recepcion':
      return { ...base, reporte, resumen: {
        total_filas: num(j.total_filas), base_kg: j.base_kg === 'microlotes' ? 'microlotes' : 'neto',
        totales: { boletas: 0, anuladas: 0, productores: 0, sacos: 0, bruto_kg: 0, tara_kg: 0, neto_kg: 0, kg: 0, ...(j.totales as object) },
        grupos: lista(j.grupos), por_calibre: lista(j.por_calibre),
      } };
    case 'calidad': {
      const vacio: GrupoCalidad = { clave: '', etiqueta: 'Total', analisis: 0, kg: 0, valores: {} };
      return { ...base, reporte, resumen: {
        total_filas: num(j.total_filas), rubros: lista(j.rubros), por_productor: lista(j.por_productor), por_zona: lista(j.por_zona),
        total: (j.total as GrupoCalidad | undefined) ?? vacio,
      } };
    }
    case 'microlotes':
      return { ...base, reporte, resumen: {
        total_filas: num(j.total_filas), por_estado: lista(j.por_estado), retenidos: normalizarFilas<FilaMicrolote>('microlotes', lista(j.retenidos)),
        total_retenidos: num(j.total_retenidos),
      } };
    case 'liquidaciones':
      return { ...base, reporte, resumen: { total_filas: num(j.total_filas), totales: lista(j.totales) } };
    case 'saldos':
      return { ...base, reporte, resumen: { total_filas: num(j.total_filas), por_moneda: lista(j.por_moneda), por_productor: lista(j.por_productor) } };
    case 'pagos':
      return { ...base, reporte, resumen: { total_filas: num(j.total_filas), por_medio: lista(j.por_medio) } };
  }
}

/** Errores de los reportes en palabras (sin el mensaje crudo de la base). */
export function mensajeErrorReporte(e: { code?: string } | null | undefined): string {
  if (!e) return '';
  if (e.code === '54000') return 'El reporte tiene demasiadas filas para bajarlo entero: acote el período o los filtros.';
  if (e.code === '42501') return 'Este reporte del acopio no está entre los que usted ve.';
  return 'No se pudo leer el reporte. Vuelva a intentarlo.';
}

// ---------------------------------------------------------------------------
// Microlotes y liquidaciones
// ---------------------------------------------------------------------------
export const ORDEN_ESTADOS = ['pendiente_laboratorio', 'retenido', 'liberado', 'rechazado', 'anulado'];

const esPct = (d: DescuentoFila) => d.forma === 'pct_kg_por_punto';
/** Clave de la columna de un descuento: regla y moneda (monto por kg) o regla y «%» (porcentaje de los kg). */
export const claveDescuento = (d: DescuentoFila) => `${d.regla}|${esPct(d) ? '%' : d.moneda}`;

/**
 * Rubros de calidad y descuentos que aparecen en las líneas (columnas del libro). Cada descuento por monto va con su
 * moneda (un mismo rubro puede descontar en Bs en una liquidación y en USD en otra): una columna por descuento y moneda,
 * y un total por kg para cada moneda (no se suman monedas distintas). Uno por porcentaje va en su propia columna (% de
 * los kg); moneda null.
 */
export function columnasLiquidacion(filas: FilaLiquidacion[]): {
  rubros: string[]; descuentos: { clave: string; regla: string; nombre: string; moneda: string | null }[]; monedasDescuento: string[];
} {
  const rubros = new Set<string>();
  const desc = new Map<string, { clave: string; regla: string; nombre: string; moneda: string | null }>();
  for (const f of filas) {
    for (const k of Object.keys(f.valores)) rubros.add(k);
    for (const d of f.descuentos) {
      if (d.exento) continue;
      const clave = claveDescuento(d);
      if (!desc.has(clave)) desc.set(clave, { clave, regla: d.regla, nombre: d.nombre || d.regla, moneda: esPct(d) ? null : d.moneda });
    }
  }
  const prioridad = ['humedad', 'dano_mayor', 'dano_menor', 'impurezas_criticas', 'impurezas'];
  const orden = (r: string) => (prioridad.includes(r) ? prioridad.indexOf(r) : prioridad.length);
  const descuentos = [...desc.values()];
  return {
    rubros: [...rubros].sort((a, b) => orden(a) - orden(b) || a.localeCompare(b)),
    descuentos,
    monedasDescuento: [...new Set(descuentos.flatMap((d) => (d.moneda ? [d.moneda] : [])))].sort(),
  };
}

/** Descuento por kg de una línea en cada moneda (suma de los de monto por kg que se aplicaron, sin mezclar monedas). */
export function descuentosKgPorMoneda(f: Pick<FilaLiquidacion, 'descuentos'>): Map<string, number> {
  const m = new Map<string, number>();
  for (const d of f.descuentos.filter((x) => x.aplica && !esPct(x))) m.set(d.moneda, (m.get(d.moneda) ?? 0) + d.monto_kg);
  for (const [k, v] of m) m.set(k, r2(v));
  return m;
}

/**
 * % de los kg descontado en una línea (suma de los descuentos por porcentaje que se aplicaron, tope 100 %), los kg
 * descontados (kg × % / 100, a 0,01 kg, como en la base) y los kg pagados. Una línea rechazada no paga kg.
 */
export function kgDescontadosLinea(f: Pick<FilaLiquidacion, 'descuentos' | 'kg' | 'estado_microlote'>): { pct: number; kg_descontados: number; kg_pagados: number } {
  if (f.estado_microlote === 'rechazado') return { pct: 0, kg_descontados: 0, kg_pagados: 0 };
  const suma = f.descuentos.filter((x) => x.aplica && esPct(x)).reduce((a, d) => a + (d.pct_aplicado ?? 0), 0);
  const pct = Math.min(Math.round(suma * 1e6) / 1e6, 100);
  const kgDesc = Math.round((f.kg * pct / 100) * 100 + Number.EPSILON) / 100;
  return { pct, kg_descontados: kgDesc, kg_pagados: r2(f.kg - kgDesc) };
}

// ---------------------------------------------------------------------------
// Saldos a pagar
// ---------------------------------------------------------------------------
export const TRAMOS_ANTIGUEDAD: { id: string; titulo: string }[] = [
  { id: '0-15', titulo: '0 a 15 días' },
  { id: '16-30', titulo: '16 a 30 días' },
  { id: '31-60', titulo: '31 a 60 días' },
  { id: '61-90', titulo: '61 a 90 días' },
  { id: '90+', titulo: 'Más de 90 días' },
];

export type Vencimiento = 'vencida' | 'vence_semana' | 'por_vencer' | 'sin_plazo';
export const TEXTO_VENCIMIENTO: Record<Vencimiento, string> = {
  vencida: 'Vencida', vence_semana: 'Vence esta semana', por_vencer: 'Por vencer', sin_plazo: 'Sin plazo',
};
/** dias_vencida = hoy − vence_el: positivo, vencida; de −6 a 0, vence en los próximos 7 días (con hoy). Igual que acopio_vencimiento(). */
export function vencimiento(diasVencida: number | null): Vencimiento {
  if (diasVencida == null) return 'sin_plazo';
  if (diasVencida > 0) return 'vencida';
  return diasVencida >= -6 ? 'vence_semana' : 'por_vencer';
}

// ---------------------------------------------------------------------------
// Tablero de la página del acopio
// ---------------------------------------------------------------------------
export type TableroAcopio = {
  recepcion?: { kg_hoy: number; boletas_hoy: number; kg_semana: number; boletas_semana: number; pendientes_laboratorio: number; kg_pendientes: number; retenidos: number; kg_retenidos: number };
  liquidaciones?: { en_revision: number; borradores: number; con_avisos: number };
  pagos?: { saldos: { moneda: string; por_pagar_cts: number; a_favor_cts: number; vencidas: number; vencen_semana: number }[] };
};

/** El jsonb de tablero_acopio() con números. */
export function leerTablero(v: unknown): TableroAcopio {
  const j = (v ?? {}) as Record<string, Record<string, unknown> | undefined>;
  const nums = <T>(o: Record<string, unknown> | undefined) => (o ? Object.fromEntries(Object.entries(o).map(([k, x]) => [k, Number(x)])) as T : undefined);
  const t: TableroAcopio = {};
  if (j.recepcion) t.recepcion = nums(j.recepcion);
  if (j.liquidaciones) t.liquidaciones = nums(j.liquidaciones);
  if (j.pagos) {
    t.pagos = {
      saldos: ((j.pagos.saldos ?? []) as Record<string, unknown>[]).map((s) => ({
        moneda: String(s.moneda), por_pagar_cts: Number(s.por_pagar_cts), a_favor_cts: Number(s.a_favor_cts), vencidas: Number(s.vencidas), vencen_semana: Number(s.vencen_semana),
      })),
    };
  }
  return t;
}
