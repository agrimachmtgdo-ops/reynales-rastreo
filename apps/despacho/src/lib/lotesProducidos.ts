/** Lotes producidos con saldo e inventario (Almacén, Fase B1). Funciones puras, sin base de datos. */
import type { Presentacion } from './lotes';

const UNIDAD: Record<string, string> = { saco_50: 'sacos', saco_40: 'sacos', big_bag_1200: 'big bags' };

export type EstadoLote = 'en_produccion' | 'en_analisis' | 'liberado' | 'retenido' | 'rechazado' | 'en_reproceso';

export const ESTADOS_LOTE: { id: EstadoLote; nombre: string; clase: string }[] = [
  { id: 'en_produccion', nombre: 'En producción', clase: 'alerta' },
  { id: 'en_analisis', nombre: 'En análisis', clase: 'alerta' },
  { id: 'liberado', nombre: 'Liberado', clase: 'ok' },
  { id: 'retenido', nombre: 'Retenido', clase: 'pendiente' },
  { id: 'en_reproceso', nombre: 'En reproceso', clase: 'alerta' },
  { id: 'rechazado', nombre: 'Rechazado', clase: 'pendiente' },
];
export const nombreEstadoLote = (e: string) => ESTADOS_LOTE.find((x) => x.id === e)?.nombre ?? e;
export const claseEstadoLote = (e: string) => ESTADOS_LOTE.find((x) => x.id === e)?.clase ?? 'gris';

export const MOTIVOS_AJUSTE: { id: string; nombre: string }[] = [
  { id: 'conteo', nombre: 'Conteo físico' },
  { id: 'rotura', nombre: 'Sacos rotos' },
  { id: 'merma', nombre: 'Merma' },
  { id: 'muestra', nombre: 'Muestra' },
  { id: 'reproceso', nombre: 'Reproceso' },
  { id: 'otro', nombre: 'Otro' },
];
export const nombreMotivo = (m: string | null) => (m ? MOTIVOS_AJUSTE.find((x) => x.id === m)?.nombre ?? m : '');

export const TIPOS_MOVIMIENTO: Record<string, string> = {
  produccion: 'Producción',
  inventario_inicial: 'Inventario inicial',
  ajuste: 'Ajuste',
  carga: 'Carga a camión',
  devolucion: 'Devuelto del camión',
  recepcion: 'Recepción en planta',
  anulacion: 'Recepción anulada',
  consumo: 'Consumo en planta',
  anulacion_consumo: 'Consumo anulado',
  anulacion_envasado: 'Envasado anulado',
  rechazo: 'Rechazado',
  separacion: 'Separado por Calidad',
  correccion: 'Corrección',
  traslado: 'Traslado entre sectores',
};

/** Días de aviso antes del vencimiento, por defecto. */
export const AVISO_VENCIMIENTO_DIAS = 30;

export interface LoteProducido {
  id: string;
  producto_id: string;
  codigo: string;
  fecha_produccion: string;
  vence: string | null;
  presentacion: Presentacion;
  nave: string | null;
  estado: EstadoLote;
  origen: 'produccion' | 'inventario_inicial';
  unidades_producidas: number | null;
  kg_producidos: number;
  saldo_unidades: number | null;
  saldo_kg: number;
  observaciones: string | null;
  creado_en: string;
  producto: { nombre: string } | null;
}

/** Días entre dos fechas AAAA-MM-DD (b − a). */
export function diasEntre(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86_400_000);
}

/** Situación del vencimiento: vencido, por vencer (dentro del aviso) o vigente; null si el producto no vence. */
export function situacionVencimiento(vence: string | null, hoy: string, aviso = AVISO_VENCIMIENTO_DIAS):
  { tipo: 'vencido' | 'por_vencer' | 'vigente'; dias: number } | null {
  if (!vence) return null;
  const dias = diasEntre(hoy, vence);
  return { tipo: dias < 0 ? 'vencido' : dias <= aviso ? 'por_vencer' : 'vigente', dias };
}

/** «580 sacos», «1 big bag» o «12.500 kg». */
export function saldoTexto(presentacion: string, unidades: number | null, kg: number): string {
  if (presentacion === 'granel' || unidades == null) return `${Number(kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
  const unidad = unidades === 1 ? (presentacion === 'big_bag_1200' ? 'big bag' : 'saco') : (UNIDAD[presentacion] ?? 'unidades');
  return `${unidades.toLocaleString('es-BO')} ${unidad}`;
}

export interface ResumenInventario {
  liberadoKg: number;
  enProcesoKg: number;
  retenidoKg: number;
  porVencer: number;
  vencidos: number;
  agotados: number;
}

/** Totales del inventario (solo lotes con saldo, salvo el conteo de agotados). */
export function resumenInventario(lotes: Pick<LoteProducido, 'estado' | 'saldo_kg' | 'vence'>[], hoy: string, aviso = AVISO_VENCIMIENTO_DIAS): ResumenInventario {
  const r: ResumenInventario = { liberadoKg: 0, enProcesoKg: 0, retenidoKg: 0, porVencer: 0, vencidos: 0, agotados: 0 };
  for (const l of lotes) {
    const kg = Number(l.saldo_kg);
    if (kg <= 0) { r.agotados++; continue; }
    if (l.estado === 'liberado') r.liberadoKg += kg;
    else if (l.estado === 'retenido' || l.estado === 'rechazado' || l.estado === 'en_reproceso') r.retenidoKg += kg;
    else r.enProcesoKg += kg;
    const v = situacionVencimiento(l.vence, hoy, aviso);
    if (v?.tipo === 'vencido') r.vencidos++;
    else if (v?.tipo === 'por_vencer') r.porVencer++;
  }
  return r;
}

/** Orden del inventario: primero lo que vence antes (FEFO); sin vencimiento al final; luego por número. */
export function ordenarFefo<T extends Pick<LoteProducido, 'vence' | 'fecha_produccion' | 'codigo'>>(lotes: T[]): T[] {
  return [...lotes].sort((a, b) =>
    (a.vence ?? '9999-12-31').localeCompare(b.vence ?? '9999-12-31')
    || a.fecha_produccion.localeCompare(b.fecha_produccion)
    || a.codigo.localeCompare(b.codigo));
}

/** Toneladas con una decimal: «87,5 t». */
export const toneladas = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;

export interface CoberturaProducto {
  producto_id: string;
  /** Lo que falta cargar con fecha dentro del horizonte (incluye lo atrasado). */
  programaKg: number;
  /** Parte de programaKg cuya fecha de carga ya pasó. */
  atrasadoKg: number;
  /** Envíos del Programa sin fecha de carga (no entran en programaKg ni en el faltante). */
  sinFechaKg: number;
  /** Fecha límite más lejana de los pedidos con envíos sin fecha. */
  sinFechaHasta: string | null;
  liberadoKg: number;
  enProcesoKg: number;
  faltaKg: number;
  /** Primer día en que lo acumulado por cargar supera lo liberado + en proceso, y cuánto falta ese día. */
  quiebre: { fecha: string; faltaKg: number } | null;
}

export interface DemandaPrograma { producto_id: string | null; kg: number; fecha?: string | null; hasta?: string | null }

/**
 * Stock contra el Programa de los próximos días (B3 + Plan de producción P0): lo que falta cargar de cada
 * producto base frente al saldo liberado y al que está en producción o análisis. Vencidos y retenidos no cuentan.
 * Las variantes (ej. Soya en grano C-1) se suman a su producto base con `baseDe`.
 * faltaKg > 0: no alcanza ni contando lo que está en proceso; `quiebre` dice desde qué día.
 */
export function coberturaPrograma(
  demanda: DemandaPrograma[],
  lotes: Pick<LoteProducido, 'producto_id' | 'estado' | 'saldo_kg' | 'vence'>[],
  hoy: string,
  baseDe: (productoId: string) => string = (id) => id,
): CoberturaProducto[] {
  const mapa = new Map<string, CoberturaProducto>();
  const fechas = new Map<string, { fecha: string; kg: number }[]>();
  const de = (id: string) => mapa.get(id) ?? mapa.set(id, {
    producto_id: id, programaKg: 0, atrasadoKg: 0, sinFechaKg: 0, sinFechaHasta: null, liberadoKg: 0, enProcesoKg: 0, faltaKg: 0, quiebre: null,
  }).get(id)!;
  for (const d of demanda) {
    if (!d.producto_id || d.kg <= 0) continue;
    const base = baseDe(d.producto_id);
    const c = de(base);
    if (d.fecha === null) {
      c.sinFechaKg += d.kg;
      if (d.hasta && (!c.sinFechaHasta || d.hasta > c.sinFechaHasta)) c.sinFechaHasta = d.hasta;
      continue;
    }
    c.programaKg += d.kg;
    const dia = !d.fecha || d.fecha < hoy ? hoy : d.fecha;
    if (d.fecha && d.fecha < hoy) c.atrasadoKg += d.kg;
    (fechas.get(base) ?? fechas.set(base, []).get(base)!).push({ fecha: dia, kg: d.kg });
  }
  for (const l of lotes) {
    const base = baseDe(l.producto_id);
    if (!mapa.has(base) || Number(l.saldo_kg) <= 0 || (l.vence && l.vence < hoy)) continue;
    if (l.estado === 'liberado') de(base).liberadoKg += Number(l.saldo_kg);
    else if (l.estado === 'en_produccion' || l.estado === 'en_analisis') de(base).enProcesoKg += Number(l.saldo_kg);
  }
  for (const c of mapa.values()) {
    const disponible = c.liberadoKg + c.enProcesoKg;
    c.faltaKg = Math.max(0, c.programaKg - disponible);
    let acumulado = 0;
    for (const f of (fechas.get(c.producto_id) ?? []).sort((x, y) => x.fecha.localeCompare(y.fecha))) {
      acumulado += f.kg;
      if (acumulado > disponible) { c.quiebre = { fecha: f.fecha, faltaKg: acumulado - disponible }; break; }
    }
  }
  return [...mapa.values()].filter((c) => c.programaKg > 0 || c.sinFechaKg > 0);
}

/** Producto base de cada producto: el propio id si no es variante. */
export function mapaBase(productos: { id: string; producto_base_id?: string | null }[]): (id: string) => string {
  const m = new Map(productos.map((p) => [p.id, p.producto_base_id || p.id]));
  return (id) => m.get(id) ?? id;
}
