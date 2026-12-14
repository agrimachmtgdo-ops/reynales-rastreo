/**
 * Finanzas · F4 · Propuesta de pagos semanal (replanteo aprobado 2026-12-14). Las reglas (firmas por el total,
 * cambio de cuenta que anula firmas, bancarización) viven en 20280224000100_fin_f4_pagos.sql; aquí solo se leen
 * y suman las filas para las pantallas.
 */
import type { Moneda } from './finanzas';
import type { Firmas } from './compras';

/** Umbrales aprobados (los mismos de la orden de compra; la base lee los vigentes de fin_firmas). */
const FIRMAS_INICIALES: Firmas = { gerente: 20000, propietario: 100000 };

export type EstadoPropuesta = 'por_firmar' | 'firmada' | 'pagada' | 'anulada';
export const ESTADO_PROPUESTA: Record<EstadoPropuesta, string> = {
  por_firmar: 'Por firmar', firmada: 'Firmada, por pagar', pagada: 'Pagada', anulada: 'Anulada',
};
export const MEDIOS_PAGO = { transferencia: 'Transferencia', cheque: 'Cheque', deposito: 'Depósito', qr: 'QR', efectivo: 'Efectivo' } as const;
export type MedioPago = keyof typeof MEDIOS_PAGO;

const num = (v: unknown) => Number(v ?? 0);
const r2 = (n: number) => Math.round(n * 100) / 100;

/** Lunes y domingo de la semana de una fecha AAAA-MM-DD (semana de lunes a domingo). */
export function semanaDe(fecha: string): { lunes: string; domingo: string } {
  const d = new Date(`${fecha}T12:00:00Z`);
  const dia = d.getUTCDay() === 0 ? 7 : d.getUTCDay();
  const lunes = new Date(d); lunes.setUTCDate(d.getUTCDate() - (dia - 1));
  const domingo = new Date(lunes); domingo.setUTCDate(lunes.getUTCDate() + 6);
  return { lunes: lunes.toISOString().slice(0, 10), domingo: domingo.toISOString().slice(0, 10) };
}

/** Quién firma una propuesta según su total en Bs: siempre alguien distinto de quien la armó. */
export function firmasPropuesta(totalBs: number, f: Firmas = FIRMAS_INICIALES): { firmas: 1 | 2; texto: string } {
  if (totalBs >= f.propietario) return { firmas: 2, texto: 'Firman gerencia y el propietario (el propietario al último).' };
  if (totalBs >= f.gerente) return { firmas: 1, texto: 'Firma gerencia o administración.' };
  return { firmas: 1, texto: 'Firma otra persona de tesorería, administración o gerencia.' };
}

export interface Pagable {
  cuota_id: string; documento_id: string; documento: string; numero_proveedor: string | null; tercero_id: string; tercero: string;
  destino: 'proveedor' | 'retencion'; moneda: Moneda; saldo: number; vence_el: string; prioridad: string; estado_documento: string;
  requiere_bancarizar: boolean; cuenta: string | null; en_propuesta: string | null;
}

export function leerPagables(data: unknown): Pagable[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({ ...(r as unknown as Pagable), saldo: num(r.saldo) }));
}

/** Suma por moneda (Bs primero). */
export function porMoneda<T extends { moneda: Moneda }>(filas: T[], valor: (f: T) => number): { moneda: Moneda; monto: number }[] {
  const m = new Map<Moneda, number>();
  for (const f of filas) m.set(f.moneda, r2((m.get(f.moneda) ?? 0) + valor(f)));
  return (['BOB', 'USD'] as Moneda[]).filter((x) => m.has(x)).map((x) => ({ moneda: x, monto: m.get(x)! }));
}

export interface PagoSemana { via: 'propuesta' | 'acopio' | 'estiba' | 'otros'; moneda: Moneda; monto: number; vencido: number; partidas: number }
export const VIA_PAGO: Record<PagoSemana['via'], string> = {
  propuesta: 'Por pagar (propuesta semanal)', acopio: 'Maní (se paga en Acopio)', estiba: 'Estiba (se paga en su módulo)', otros: 'Otros',
};

export function leerPagosSemana(data: unknown): PagoSemana[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as PagoSemana), monto: num(r.monto), vencido: num(r.vencido), partidas: num(r.partidas),
  }));
}
