/**
 * Finanzas · F3 · Ventas en el libro (replanteo aprobado 2026-12-14): la deuda del cliente nace con la factura.
 * La regla vive en 20280227000100_fin_f3_ventas.sql; aquí solo se leen y suman las filas para las pantallas.
 */
import type { Moneda } from './finanzas';

export interface PorFacturar {
  pedido_id: string; codigo: string; tercero_id: string; cliente: string; moneda: Moneda; valor_pedido: number; facturado: number;
  por_facturar: number; toneladas: number; despachado_t: number; despachado_sin_facturar: number; cobrado_adelantado: number; estado: string;
}

const num = (v: unknown) => Number(v ?? 0);
const r2 = (n: number) => Math.round(n * 100) / 100;

export function leerPorFacturar(data: unknown): PorFacturar[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as PorFacturar),
    valor_pedido: num(r.valor_pedido), facturado: num(r.facturado), por_facturar: num(r.por_facturar), toneladas: num(r.toneladas),
    despachado_t: num(r.despachado_t), despachado_sin_facturar: num(r.despachado_sin_facturar), cobrado_adelantado: num(r.cobrado_adelantado),
  }));
}

export interface TotalVentas { moneda: Moneda; porFacturar: number; despachado: number; cobrado: number; pedidos: number }

/** Totales por moneda (Bs primero). */
export function totalesVentas(filas: PorFacturar[]): TotalVentas[] {
  const m = new Map<Moneda, TotalVentas>();
  for (const f of filas) {
    const t = m.get(f.moneda) ?? { moneda: f.moneda, porFacturar: 0, despachado: 0, cobrado: 0, pedidos: 0 };
    t.porFacturar = r2(t.porFacturar + f.por_facturar);
    t.despachado = r2(t.despachado + f.despachado_sin_facturar);
    t.cobrado = r2(t.cobrado + f.cobrado_adelantado);
    t.pedidos += 1;
    m.set(f.moneda, t);
  }
  return (['BOB', 'USD'] as Moneda[]).filter((x) => m.has(x)).map((x) => m.get(x)!);
}

export interface Anticipo { origen: string; sentido: 'entregado' | 'recibido'; tercero: string; moneda: Moneda; saldo: number; detalle: string; ruta: string }

/** Anticipos recibidos de clientes (le debemos mercadería o factura), por moneda. */
export function recibidosPorMoneda(filas: Anticipo[]): { moneda: Moneda; monto: number }[] {
  const m = new Map<Moneda, number>();
  for (const f of filas) if (f.sentido === 'recibido') m.set(f.moneda, r2((m.get(f.moneda) ?? 0) + Number(f.saldo)));
  return (['BOB', 'USD'] as Moneda[]).filter((x) => m.has(x)).map((x) => ({ moneda: x, monto: m.get(x)! }));
}
