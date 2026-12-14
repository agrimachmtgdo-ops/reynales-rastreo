/**
 * Finanzas · F2 · Compras con orden de compra (replanteo aprobado 2026-12-14). Textos y cálculos puros.
 * Las reglas (firmas por monto, tolerancias, cotejo de tres vías) viven en 20280226000100_fin_f2_compras.sql.
 */
import type { Moneda } from './finanzas';

export type Categoria = 'soya' | 'aditivos' | 'sacos' | 'insumos' | 'repuestos' | 'otro';
export const CATEGORIAS: Record<Categoria, string> = {
  soya: 'Soya', aditivos: 'Aditivos', sacos: 'Sacos y envases', insumos: 'Insumos', repuestos: 'Repuestos', otro: 'Otro',
};
export type Unidad = 'kg' | 't' | 'unidad' | 'bolsa' | 'litro' | 'metro' | 'juego';
export const UNIDADES: Record<Unidad, string> = {
  kg: 'kg', t: 't', unidad: 'unidades', bolsa: 'bolsas', litro: 'litros', metro: 'metros', juego: 'juegos',
};
export type EstadoOc = 'por_firmar' | 'aprobada' | 'cerrada' | 'anulada';
export const ESTADO_OC: Record<EstadoOc, string> = {
  por_firmar: 'Por firmar', aprobada: 'Abierta', cerrada: 'Cerrada', anulada: 'Anulada',
};
export const AVANCE: Record<string, string> = { sin_recibir: 'Sin recibir', parcial: 'Recibida en parte', recibida: 'Recibida' };

export interface Firmas { gerente: number; propietario: number }
export const FIRMAS_INICIALES: Firmas = { gerente: 20000, propietario: 100000 };

const r2 = (n: number) => Math.round(n * 100) / 100;

/** Monto de una línea y total de la orden, como los calcula la base (redondeo por línea). */
export function montoLinea(cantidad: number, precio: number): number {
  return r2(cantidad * precio);
}
export function totalOrden(lineas: { cantidad: number; precio: number }[]): number {
  return r2(lineas.reduce((a, l) => a + (l.cantidad > 0 && l.precio > 0 ? montoLinea(l.cantidad, l.precio) : 0), 0));
}

/** Quién firma una orden según su equivalente en Bs (gerencia desde 20.000; además el propietario desde 100.000). */
export function quienFirma(equivalenteBs: number, f: Firmas = FIRMAS_INICIALES): { firmas: 0 | 1 | 2; texto: string } {
  if (equivalenteBs >= f.propietario) return { firmas: 2, texto: 'Firman gerencia y el propietario' };
  if (equivalenteBs >= f.gerente) return { firmas: 1, texto: 'Firma gerencia' };
  return { firmas: 0, texto: 'No necesita firma: queda aprobada al guardarla' };
}

export interface OrdenFila {
  id: string; numero: string; tercero_id: string; proveedor: string; categoria: Categoria; fecha: string;
  entrega_esperada: string | null; moneda: Moneda; total: number; recibido_monto: number; facturado_monto: number;
  estado: EstadoOc; firmas_requeridas: number; firmas: number; avance: keyof typeof AVANCE;
}
export function leerOrdenes(data: unknown): OrdenFila[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as OrdenFila),
    total: Number(r.total ?? 0), recibido_monto: Number(r.recibido_monto ?? 0), facturado_monto: Number(r.facturado_monto ?? 0),
    firmas_requeridas: Number(r.firmas_requeridas ?? 0), firmas: Number(r.firmas ?? 0),
  }));
}

export interface SinFacturar {
  orden_id: string; numero: string; tercero_id: string; proveedor: string; linea: string; unidad: Unidad; moneda: Moneda;
  recibido: number; facturado: number; pendiente: number; precio: number; monto: number; desde: string | null;
}
export function leerSinFacturar(data: unknown): SinFacturar[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as SinFacturar),
    recibido: Number(r.recibido ?? 0), facturado: Number(r.facturado ?? 0), pendiente: Number(r.pendiente ?? 0),
    precio: Number(r.precio ?? 0), monto: Number(r.monto ?? 0),
  }));
}
/** Recibido sin facturar por moneda (Bs primero). */
export function sinFacturarPorMoneda(filas: SinFacturar[]): { moneda: Moneda; monto: number }[] {
  const m = new Map<Moneda, number>();
  for (const f of filas) m.set(f.moneda, r2((m.get(f.moneda) ?? 0) + f.monto));
  return (['BOB', 'USD'] as Moneda[]).filter((x) => m.has(x)).map((x) => ({ moneda: x, monto: m.get(x)! }));
}

/** Cantidad con hasta 3 decimales, sin ceros de sobra. */
export function cantidad(n: number): string {
  return n.toLocaleString('es-BO', { maximumFractionDigits: 3 });
}

/** Lee un número escrito con coma o punto decimal («1.234,5», «1234.5», «1,5»). */
export function leerNumero(texto: string | null | undefined): number | null {
  const t = (texto ?? '').trim().replace(/\s/g, '');
  if (!t) return null;
  let s = t;
  if (s.includes(',') && s.includes('.')) s = s.lastIndexOf(',') > s.lastIndexOf('.') ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '');
  else if (s.includes(',')) s = s.replace(',', '.');
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}
