/**
 * Fase 1 · E · Reportes del acopio de maní: filtros, agrupaciones, promedios ponderados y antigüedad de saldos.
 *
 * La base devuelve filas de detalle (reporte_acopio_recepcion, _calidad, _microlotes, _liquidaciones, _pagos y
 * _saldos, migración 20271010000100) y aquí se arman las cifras de la pantalla, del Excel y del CSV. Sin
 * dependencias del servidor: lo prueban apps/despacho/pruebas/acopioReportes.test.ts con cuentas hechas a mano (y la
 * base, las mismas cifras en supabase/tests/439_acopio_reportes_encendido.sql).
 */
import { REPORTES_ACOPIO, type ReporteAcopio } from './acopioPermisos.ts';

export type { ReporteAcopio } from './acopioPermisos.ts';

export const REPORTES: Record<ReporteAcopio, { titulo: string; bajada: string }> = {
  recepcion: { titulo: 'Acopio por período', bajada: 'Kg netos recibidos por día, semana, comunidad o zona, municipio o productor, y por calibre (de los microlotes). Las boletas anuladas no suman.' },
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

/** Comunidad o zona sin mayúsculas ni espacios de más (como acopio_zona_normal en la base): para agrupar. */
export const zonaNormal = (z: string | null | undefined) => {
  const t = (z ?? '').replace(/\s+/g, ' ').trim().toLowerCase();
  return t || null;
};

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
  let hasta = FECHA.test(uno('hasta')) ? uno('hasta') : hoy;
  let desde = FECHA.test(uno('desde')) ? uno('desde') : sumarDias(hasta, -29);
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
  boleta_id: string; boleta_numero: number; fecha: string; microlote_id: string | null; microlote: string | null; calibre: string | null;
  kg: number; origen: 'microlote' | 'boleta'; rubro: string; nombre: string; unidad: string; valor: number; orden: number;
};
export type DescuentoFila = { regla: string; nombre: string; rubro: string; valor: number; umbral: number; monto_kg: number; moneda: string; aplica: boolean };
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
      }));
    }
    return g as T;
  });
}

// ---------------------------------------------------------------------------
// Acopio por período
// ---------------------------------------------------------------------------
export type TotalesRecepcion = { boletas: number; anuladas: number; productores: number; sacos: number; brutoKg: number; taraKg: number; netoKg: number };
const r1 = (n: number) => Math.round(n * 10) / 10;
const r2 = (n: number) => Math.round(n * 100) / 100;

export function totalesRecepcion(filas: FilaRecepcion[]): TotalesRecepcion {
  const v = filas.filter((b) => !b.anulada);
  return {
    boletas: v.length, anuladas: filas.length - v.length, productores: new Set(v.map((b) => b.proveedor_id)).size,
    sacos: v.reduce((a, b) => a + b.sacos, 0), brutoKg: r1(v.reduce((a, b) => a + b.bruto_kg, 0)),
    taraKg: r1(v.reduce((a, b) => a + b.tara_kg, 0)), netoKg: r1(v.reduce((a, b) => a + b.neto_kg, 0)),
  };
}

export type GrupoRecepcion = { clave: string; etiqueta: string; boletas: number; productores: number; sacos: number; netoKg: number; pct: number };

/** Kg netos por día, semana (de lunes), zona, municipio o productor, sin las boletas anuladas. */
export function agruparRecepcion(filas: FilaRecepcion[], por: Agrupacion): GrupoRecepcion[] {
  const v = filas.filter((b) => !b.anulada);
  const total = v.reduce((a, b) => a + b.neto_kg, 0);
  const grupos = new Map<string, { etiqueta: string; boletas: number; prod: Set<string>; sacos: number; kg: number }>();
  for (const b of v) {
    const [clave, etiqueta] =
      por === 'dia' ? [b.fecha, fechaTexto(b.fecha)]
      : por === 'semana' ? [lunesDeFecha(b.fecha), `Semana del ${fechaTexto(lunesDeFecha(b.fecha))}`]
      : por === 'zona' ? [zonaNormal(b.zona) ?? '', b.zona?.replace(/\s+/g, ' ').trim() || 'Sin comunidad o zona']
      : por === 'municipio' ? [zonaNormal(b.municipio) ?? '', b.municipio?.replace(/\s+/g, ' ').trim() || 'Sin municipio']
      : [b.proveedor_id, `${b.productor} (${b.codigo_productor})`];
    const g = grupos.get(clave) ?? { etiqueta, boletas: 0, prod: new Set<string>(), sacos: 0, kg: 0 };
    g.boletas += 1; g.prod.add(b.proveedor_id); g.sacos += b.sacos; g.kg += b.neto_kg;
    grupos.set(clave, g);
  }
  const lista = [...grupos.entries()].map(([clave, g]) => ({
    clave, etiqueta: g.etiqueta, boletas: g.boletas, productores: g.prod.size, sacos: g.sacos, netoKg: r1(g.kg), pct: total > 0 ? r2((100 * g.kg) / total) : 0,
  }));
  return por === 'dia' || por === 'semana'
    ? lista.sort((a, b) => a.clave.localeCompare(b.clave))
    : por === 'productor' ? lista.sort((a, b) => b.netoKg - a.netoKg || a.etiqueta.localeCompare(b.etiqueta, 'es'))
    : lista.sort((a, b) => (a.clave === '' ? 1 : b.clave === '' ? -1 : a.etiqueta.localeCompare(b.etiqueta, 'es')));
}

/** Kg por calibre de los microlotes sin anular (sin calibre al final). */
export function kgPorCalibre(filas: Pick<FilaMicrolote, 'calibre' | 'kg' | 'estado'>[]): { calibre: string; microlotes: number; kg: number; pct: number }[] {
  const v = filas.filter((m) => m.estado !== 'anulado');
  const total = v.reduce((a, m) => a + m.kg, 0);
  const g = new Map<string, { n: number; kg: number }>();
  for (const m of v) {
    const k = m.calibre ?? '';
    const x = g.get(k) ?? { n: 0, kg: 0 };
    x.n += 1; x.kg += m.kg; g.set(k, x);
  }
  return [...g.entries()].sort(([a], [b]) => (a === '' ? 1 : b === '' ? -1 : a.localeCompare(b, 'es')))
    .map(([k, x]) => ({ calibre: k || 'Sin calibre', microlotes: x.n, kg: r2(x.kg), pct: total > 0 ? r2((100 * x.kg) / total) : 0 }));
}

// ---------------------------------------------------------------------------
// Calidad promedio (ponderada por kg)
// ---------------------------------------------------------------------------
export type Rubro = { rubro: string; nombre: string; unidad: string; orden: number };
export type GrupoCalidad = { clave: string; etiqueta: string; kg: number; muestras: number; valores: Record<string, number | null> };

/** Rubros que aparecen en las filas, en el orden del catálogo. */
export function rubrosDe(filas: FilaCalidad[]): Rubro[] {
  const m = new Map<string, Rubro>();
  for (const f of filas) if (!m.has(f.rubro)) m.set(f.rubro, { rubro: f.rubro, nombre: f.nombre, unidad: f.unidad, orden: f.orden });
  return [...m.values()].sort((a, b) => a.orden - b.orden || a.rubro.localeCompare(b.rubro));
}

/**
 * Promedio de cada rubro ponderado por kg: Σ (valor × kg) ÷ Σ kg de las partes (microlote o boleta) que tienen ese
 * rubro, por productor o por zona, más la fila «Total». Redondeado a 2 decimales.
 */
export function calidadPromedio(filas: FilaCalidad[], por: 'productor' | 'zona'): { rubros: Rubro[]; grupos: GrupoCalidad[]; total: GrupoCalidad } {
  const rubros = rubrosDe(filas);
  type Acum = { etiqueta: string; partes: Map<string, number>; suma: Map<string, { vk: number; k: number }> };
  const nuevo = (etiqueta: string): Acum => ({ etiqueta, partes: new Map(), suma: new Map() });
  const grupos = new Map<string, Acum>();
  const total = nuevo('Total');
  for (const f of filas) {
    const [clave, etiqueta] = por === 'productor' ? [f.proveedor_id, `${f.productor} (${f.codigo_productor})`]
      : [zonaNormal(f.zona) ?? '', f.zona?.replace(/\s+/g, ' ').trim() || 'Sin comunidad o zona'];
    const g = grupos.get(clave) ?? nuevo(etiqueta);
    grupos.set(clave, g);
    const parte = f.microlote_id ?? `b:${f.boleta_id}`;
    for (const a of [g, total]) {
      a.partes.set(parte, f.kg);
      const s = a.suma.get(f.rubro) ?? { vk: 0, k: 0 };
      s.vk += f.valor * f.kg; s.k += f.kg; a.suma.set(f.rubro, s);
    }
  }
  const cerrar = (clave: string, a: Acum): GrupoCalidad => ({
    clave, etiqueta: a.etiqueta, muestras: a.partes.size, kg: r2([...a.partes.values()].reduce((x, y) => x + y, 0)),
    valores: Object.fromEntries(rubros.map((r) => { const s = a.suma.get(r.rubro); return [r.rubro, s && s.k > 0 ? r2(s.vk / s.k) : null]; })),
  });
  return {
    rubros,
    grupos: [...grupos.entries()].map(([k, a]) => cerrar(k, a)).sort((a, b) => a.etiqueta.localeCompare(b.etiqueta, 'es')),
    total: cerrar('', total),
  };
}

// ---------------------------------------------------------------------------
// Microlotes
// ---------------------------------------------------------------------------
export const ORDEN_ESTADOS = ['pendiente_laboratorio', 'retenido', 'liberado', 'rechazado', 'anulado'];

export function microlotesPorEstado(filas: Pick<FilaMicrolote, 'estado' | 'kg'>[]): { estado: string; microlotes: number; kg: number }[] {
  return ORDEN_ESTADOS.map((estado) => {
    const v = filas.filter((m) => m.estado === estado);
    return { estado, microlotes: v.length, kg: r2(v.reduce((a, m) => a + m.kg, 0)) };
  }).filter((x) => x.microlotes > 0);
}

// ---------------------------------------------------------------------------
// Liquidaciones
// ---------------------------------------------------------------------------
export const ORDEN_LIQUIDACION = ['borrador', 'en_revision', 'aprobada', 'anulada'];

/** Por estado y moneda: liquidaciones, kg, importe antes de descuentos e importe (suma de las líneas). */
export function totalesLiquidaciones(filas: FilaLiquidacion[]): { estado: string; moneda: string; liquidaciones: number; kg: number; bruto: number; importe: number }[] {
  const g = new Map<string, { estado: string; moneda: string; ids: Set<string>; kg: number; bruto: number; importe: number }>();
  for (const f of filas) {
    const k = `${f.estado}|${f.moneda}`;
    const x = g.get(k) ?? { estado: f.estado, moneda: f.moneda, ids: new Set<string>(), kg: 0, bruto: 0, importe: 0 };
    x.ids.add(f.liquidacion_id); x.kg += f.kg; x.bruto += f.importe_bruto; x.importe += f.importe;
    g.set(k, x);
  }
  return [...g.values()]
    .sort((a, b) => ORDEN_LIQUIDACION.indexOf(a.estado) - ORDEN_LIQUIDACION.indexOf(b.estado) || a.moneda.localeCompare(b.moneda))
    .map((x) => ({ estado: x.estado, moneda: x.moneda, liquidaciones: x.ids.size, kg: r2(x.kg), bruto: r2(x.bruto), importe: r2(x.importe) }));
}

/** Rubros de calidad y reglas de descuento que aparecen en las líneas (columnas del libro). */
export function columnasLiquidacion(filas: FilaLiquidacion[]): { rubros: string[]; descuentos: { regla: string; nombre: string }[] } {
  const rubros = new Set<string>();
  const desc = new Map<string, string>();
  for (const f of filas) {
    for (const k of Object.keys(f.valores)) rubros.add(k);
    for (const d of f.descuentos) if (!desc.has(d.regla)) desc.set(d.regla, d.nombre || d.regla);
  }
  const prioridad = ['humedad', 'dano_mayor', 'dano_menor', 'impurezas_criticas', 'impurezas'];
  const orden = (r: string) => (prioridad.includes(r) ? prioridad.indexOf(r) : prioridad.length);
  return {
    rubros: [...rubros].sort((a, b) => orden(a) - orden(b) || a.localeCompare(b)),
    descuentos: [...desc.entries()].map(([regla, nombre]) => ({ regla, nombre })),
  };
}

/** Descuento por kg de una línea (suma de los que se aplicaron). */
export const descuentoKgLinea = (f: Pick<FilaLiquidacion, 'descuentos'>) => r2(f.descuentos.filter((d) => d.aplica).reduce((a, d) => a + d.monto_kg, 0));

// ---------------------------------------------------------------------------
// Pagos
// ---------------------------------------------------------------------------
/** Pagos vigentes por medio y moneda (los anulados no suman). Montos en centavos. */
export function pagosPorMedio(filas: FilaPago[]): { medio: string; moneda: string; pagos: number; anticipos: number; montoCts: number; aplicadoCts: number; disponibleCts: number }[] {
  const g = new Map<string, { medio: string; moneda: string; pagos: number; anticipos: number; montoCts: number; aplicadoCts: number; disponibleCts: number }>();
  for (const p of filas.filter((x) => !x.anulado)) {
    const k = `${p.medio}|${p.moneda}`;
    const x = g.get(k) ?? { medio: p.medio, moneda: p.moneda, pagos: 0, anticipos: 0, montoCts: 0, aplicadoCts: 0, disponibleCts: 0 };
    if (p.tipo === 'anticipo') x.anticipos += 1; else x.pagos += 1;
    x.montoCts += p.monto_cts; x.aplicadoCts += p.aplicado_cts; x.disponibleCts += p.disponible_cts;
    g.set(k, x);
  }
  const orden = ['efectivo', 'transferencia', 'cheque', 'deposito'];
  return [...g.values()].sort((a, b) => orden.indexOf(a.medio) - orden.indexOf(b.medio) || a.moneda.localeCompare(b.moneda));
}

// ---------------------------------------------------------------------------
// Saldos a pagar y antigüedad
// ---------------------------------------------------------------------------
export const TRAMOS_ANTIGUEDAD: { id: string; titulo: string; hasta: number }[] = [
  { id: '0-15', titulo: '0 a 15 días', hasta: 15 },
  { id: '16-30', titulo: '16 a 30 días', hasta: 30 },
  { id: '31-60', titulo: '31 a 60 días', hasta: 60 },
  { id: '61-90', titulo: '61 a 90 días', hasta: 90 },
  { id: '90+', titulo: 'Más de 90 días', hasta: Infinity },
];
export const tramoAntiguedad = (dias: number) => TRAMOS_ANTIGUEDAD.find((t) => dias <= t.hasta)!.id;

export type Vencimiento = 'vencida' | 'vence_semana' | 'por_vencer' | 'sin_plazo';
export const TEXTO_VENCIMIENTO: Record<Vencimiento, string> = {
  vencida: 'Vencida', vence_semana: 'Vence esta semana', por_vencer: 'Por vencer', sin_plazo: 'Sin plazo',
};
/** dias_vencida = hoy − vence_el: positivo, vencida; de −6 a 0, vence en los próximos 7 días (con hoy). */
export function vencimiento(diasVencida: number | null): Vencimiento {
  if (diasVencida == null) return 'sin_plazo';
  if (diasVencida > 0) return 'vencida';
  return diasVencida >= -6 ? 'vence_semana' : 'por_vencer';
}

export type AntiguedadMoneda = { moneda: string; tramos: { id: string; titulo: string; cuentas: number; saldoCts: number }[]; porPagarCts: number; aFavorCts: number; netoCts: number;
  vencidoCts: number; venceSemanaCts: number; vencidas: number; vencenSemana: number };

/** Por moneda: saldo de las cuentas por tramo de antigüedad, vencido, a vencer esta semana y lo que está a favor. */
export function antiguedadSaldos(filas: FilaSaldo[]): AntiguedadMoneda[] {
  const monedas = [...new Set(filas.map((f) => f.moneda))].sort();
  return monedas.map((moneda) => {
    const cuentas = filas.filter((f) => f.moneda === moneda && f.tipo === 'cuenta');
    const aFavor = filas.filter((f) => f.moneda === moneda && f.tipo === 'a_favor').reduce((a, f) => a + f.saldo_cts, 0);
    const porPagar = cuentas.reduce((a, f) => a + f.saldo_cts, 0);
    const venc = cuentas.filter((f) => vencimiento(f.dias_vencida) === 'vencida');
    const sem = cuentas.filter((f) => vencimiento(f.dias_vencida) === 'vence_semana');
    return {
      moneda,
      tramos: TRAMOS_ANTIGUEDAD.map((t) => {
        const v = cuentas.filter((f) => tramoAntiguedad(f.dias_antiguedad) === t.id);
        return { id: t.id, titulo: t.titulo, cuentas: v.length, saldoCts: v.reduce((a, f) => a + f.saldo_cts, 0) };
      }),
      porPagarCts: porPagar, aFavorCts: aFavor, netoCts: porPagar - aFavor,
      vencidoCts: venc.reduce((a, f) => a + f.saldo_cts, 0), venceSemanaCts: sem.reduce((a, f) => a + f.saldo_cts, 0),
      vencidas: venc.length, vencenSemana: sem.length,
    };
  });
}

export type SaldoProductorFila = { proveedor_id: string; productor: string; codigo: string; zona: string | null; moneda: string; cuentas: number;
  porPagarCts: number; aFavorCts: number; netoCts: number; vencidoCts: number; venceSemanaCts: number; masAntigua: number | null };

/** Por productor y moneda: por pagar, a favor, neto, vencido y lo que vence esta semana. */
export function saldosPorProductor(filas: FilaSaldo[]): SaldoProductorFila[] {
  const g = new Map<string, SaldoProductorFila>();
  for (const f of filas) {
    const k = `${f.proveedor_id}|${f.moneda}`;
    const x = g.get(k) ?? { proveedor_id: f.proveedor_id, productor: f.productor, codigo: f.codigo_productor, zona: f.zona, moneda: f.moneda,
      cuentas: 0, porPagarCts: 0, aFavorCts: 0, netoCts: 0, vencidoCts: 0, venceSemanaCts: 0, masAntigua: null };
    if (f.tipo === 'cuenta') {
      x.cuentas += 1; x.porPagarCts += f.saldo_cts;
      const v = vencimiento(f.dias_vencida);
      if (v === 'vencida') x.vencidoCts += f.saldo_cts;
      if (v === 'vence_semana') x.venceSemanaCts += f.saldo_cts;
      x.masAntigua = Math.max(x.masAntigua ?? 0, f.dias_antiguedad);
    } else x.aFavorCts += f.saldo_cts;
    x.netoCts = x.porPagarCts - x.aFavorCts;
    g.set(k, x);
  }
  return [...g.values()].sort((a, b) => b.vencidoCts - a.vencidoCts || b.porPagarCts - a.porPagarCts || a.productor.localeCompare(b.productor, 'es'));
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
