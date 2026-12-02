/** Lotes producidos con saldo e inventario (Almacén, Fase B1). Funciones puras, sin base de datos. */
import type { Presentacion } from './lotes';

const UNIDAD: Record<string, string> = { saco_50: 'sacos', saco_40: 'sacos', big_bag_1200: 'big bags' };

export type EstadoLote = 'en_produccion' | 'en_analisis' | 'liberado' | 'retenido';

export const ESTADOS_LOTE: { id: EstadoLote; nombre: string; clase: string }[] = [
  { id: 'en_produccion', nombre: 'En producción', clase: 'alerta' },
  { id: 'en_analisis', nombre: 'En análisis', clase: 'alerta' },
  { id: 'liberado', nombre: 'Liberado', clase: 'ok' },
  { id: 'retenido', nombre: 'Retenido', clase: 'pendiente' },
];
export const nombreEstadoLote = (e: string) => ESTADOS_LOTE.find((x) => x.id === e)?.nombre ?? e;
export const claseEstadoLote = (e: string) => ESTADOS_LOTE.find((x) => x.id === e)?.clase ?? 'gris';

export const MOTIVOS_AJUSTE: { id: string; nombre: string }[] = [
  { id: 'conteo', nombre: 'Diferencia de conteo' },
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
    else if (l.estado === 'retenido') r.retenidoKg += kg;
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
