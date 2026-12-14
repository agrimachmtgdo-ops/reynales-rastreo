import type { Moneda } from './tesoreria.ts';

/** ERP · E6b · fondos por rendir y caja chica de fondo fijo (reglas en 20280220000100_erp_e6b_fondos_caja_chica.sql). */

export type EstadoFondo = 'por_aprobar' | 'entregado' | 'en_revision' | 'cerrado' | 'rechazado' | 'anulado';
export const ESTADO_FONDO: Record<EstadoFondo, string> = {
  por_aprobar: 'Por aprobar', entregado: 'Rindiendo', en_revision: 'Rendición en revisión', cerrado: 'Rendido',
  rechazado: 'Rechazado', anulado: 'Anulado',
};

export type TipoDoc = 'factura' | 'recibo' | 'sin_documento';
export const TIPO_DOC: Record<TipoDoc, string> = { factura: 'Factura', recibo: 'Recibo', sin_documento: 'Sin documento' };

export interface FondoFila {
  fondo_id: string; numero: string; tercero_id: string; custodio: string; finalidad: string; centro: string | null; fecha: string; rinde_hasta: string;
  moneda: Moneda; monto: number; gastado: number; comprobantes: number; sin_foto: number; devolucion: number; reintegro: number;
  reintegro_pagado: boolean; estado: EstadoFondo; dias_atraso: number | null; cuenta: string; medio: string;
  aprobaciones_requeridas: number; aprobaciones: number; requiere_propietario: boolean; puedo_aprobar: boolean; puedo_revisar: boolean;
  observacion: string | null; registrado_por: string | null; enviado_por: string | null; libro_numero: string | null; libro_estado: string | null;
  motivo_cierre: string | null;
}

export interface GastoFondo {
  id: string; fecha: string; comprobante: string; tipo_doc: TipoDoc; concepto_id: string; concepto: string; centro_id: string | null;
  centro: string | null; monto: number; foto_ruta: string | null;
}

export interface CajaChica {
  caja_id: string; caja: string; moneda: Moneda; planta: string | null; custodio: string | null; fondo_fijo: number; saldo_confirmado: number;
  efectivo_previsto: number; gastado: number; gastos: number; observados: number; n_observados: number; primer_gasto: string | null;
  vence: string | null; dias_atraso: number | null; rendicion_id: string | null; rendicion_numero: string | null; rendicion_total: number | null;
  rendicion_puedo_revisar: boolean; ultimo_arqueo: string | null; tope_gasto: number; dias_rendicion: number;
}

export type EstadoGastoCaja = 'registrado' | 'observado' | 'rendido' | 'anulado';
export const ESTADO_GASTO_CAJA: Record<EstadoGastoCaja, string> = {
  registrado: 'Con comprobante', observado: 'Observado', rendido: 'Rendido', anulado: 'Anulado',
};

export interface GastoCaja {
  id: string; fecha: string; descripcion: string; tipo_doc: TipoDoc; concepto_id: string; concepto: string; centro_id: string | null;
  centro: string | null; monto: number; foto_ruta: string | null; estado: EstadoGastoCaja; observacion: string | null; rendicion: string | null;
  libro_numero: string | null; libro_estado: string | null; registrado_por: string | null;
}

export interface RendicionCaja {
  id: string; numero: string; desde: string; hasta: string; total: number; gastos: number; estado: 'en_revision' | 'aprobada' | 'devuelta';
  banco: string; enviado_por: string | null; enviado_en: string; revisado_por: string | null; motivo: string | null;
  libro_numero: string | null; libro_estado: string | null;
}

const num = (v: unknown) => Number(v ?? 0);
const numONull = (v: unknown) => (v === null || v === undefined ? null : Number(v));
const r2 = (n: number) => Math.round(n * 100) / 100;

export function leerFondos(data: unknown): FondoFila[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as FondoFila),
    monto: num(r.monto), gastado: num(r.gastado), devolucion: num(r.devolucion), reintegro: num(r.reintegro),
    comprobantes: num(r.comprobantes), sin_foto: num(r.sin_foto), aprobaciones: num(r.aprobaciones),
    aprobaciones_requeridas: num(r.aprobaciones_requeridas), dias_atraso: numONull(r.dias_atraso),
  }));
}

export function leerGastosFondo(data: unknown): GastoFondo[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({ ...(r as unknown as GastoFondo), monto: num(r.monto) }));
}

export function leerCajas(data: unknown): CajaChica[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as CajaChica),
    fondo_fijo: num(r.fondo_fijo), saldo_confirmado: num(r.saldo_confirmado), efectivo_previsto: num(r.efectivo_previsto),
    gastado: num(r.gastado), gastos: num(r.gastos), observados: num(r.observados), n_observados: num(r.n_observados),
    dias_atraso: numONull(r.dias_atraso), rendicion_total: numONull(r.rendicion_total), tope_gasto: num(r.tope_gasto),
    dias_rendicion: num(r.dias_rendicion),
  }));
}

export function leerGastosCaja(data: unknown): GastoCaja[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({ ...(r as unknown as GastoCaja), monto: num(r.monto) }));
}

export function leerRendicionesCaja(data: unknown): RendicionCaja[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({ ...(r as unknown as RendicionCaja), total: num(r.total), gastos: num(r.gastos) }));
}

/**
 * Cuadre de una rendición: gastos + devolución contra lo entregado. Queda por rendir lo que falta; si los gastos pasan
 * lo entregado, la diferencia es un reintegro (y no hay devolución). Igual que enviar_rendicion_fondo en la base.
 */
export function cuadreRendicion(entregado: number, gastos: number, devolucion: number): {
  queda: number; reintegro: number; devolucionDeMas: boolean; cuadra: boolean;
} {
  const queda = r2(Math.max(0, entregado - gastos - devolucion));
  const reintegro = gastos > entregado ? r2(gastos - entregado) : 0;
  const devolucionDeMas = devolucion > 0 && r2(gastos + devolucion) > entregado;
  return { queda, reintegro, devolucionDeMas, cuadra: queda === 0 && !devolucionDeMas };
}

/** Lo que conviene devolver para cerrar el fondo: lo entregado menos lo gastado (nunca negativo). */
export function devolucionSugerida(entregado: number, gastos: number): number {
  return r2(Math.max(0, entregado - gastos));
}

/** Tarjetas de fondos: en manos de personas (entregado, sin cerrar), atrasados y por aprobar. */
export function resumenFondos(fondos: FondoFila[]): {
  enManos: { moneda: Moneda; monto: number; fondos: number }[]; atrasados: number; porAprobar: number; enRevision: number; reintegros: number;
} {
  const m = new Map<Moneda, { monto: number; fondos: number }>();
  for (const f of fondos) {
    if (f.estado !== 'entregado' && f.estado !== 'en_revision') continue;
    const g = m.get(f.moneda) ?? { monto: 0, fondos: 0 };
    g.monto = r2(g.monto + f.monto); g.fondos += 1;
    m.set(f.moneda, g);
  }
  return {
    enManos: [...m].map(([moneda, g]) => ({ moneda, ...g })).sort((a, b) => (a.moneda === b.moneda ? 0 : a.moneda === 'BOB' ? -1 : 1)),
    atrasados: fondos.filter((f) => f.estado === 'entregado' && (f.dias_atraso ?? 0) > 0).length,
    porAprobar: fondos.filter((f) => f.estado === 'por_aprobar').length,
    enRevision: fondos.filter((f) => f.estado === 'en_revision').length,
    reintegros: fondos.filter((f) => f.estado === 'cerrado' && f.reintegro > 0 && !f.reintegro_pagado).length,
  };
}

/** «Efectivo + gastado sin reponer = fondo fijo»: la diferencia es lo que el arqueo debería explicar. */
export function cuadreCaja(c: Pick<CajaChica, 'efectivo_previsto' | 'gastado' | 'observados' | 'fondo_fijo' | 'rendicion_total'>): number {
  return r2(c.efectivo_previsto + c.gastado + c.observados + (c.rendicion_total ?? 0) - c.fondo_fijo);
}
