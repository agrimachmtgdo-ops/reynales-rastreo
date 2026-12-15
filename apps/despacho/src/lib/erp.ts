/**
 * ERP · Fase 1 · Compras y deudas: textos y tipos de las pantallas. Las reglas (quién registra, aprueba y paga,
 * el libro de deudas) viven en la base: supabase/migrations/20280301000100_erp_fase1_compras_deudas.sql.
 */
export type Moneda = 'BOB' | 'USD';

export const CARGOS: Record<string, string> = {
  gerente_general: 'Gerente General',
  jefe_adm_financiero: 'Jefe administrativo financiero',
  auxiliar_adm: 'Auxiliar administrativo',
  despacho: 'Encargado de despacho',
  comercial: 'Comercial',
};

export const ROLES_TERCERO: Record<string, string> = {
  cliente: 'Cliente', proveedor: 'Proveedor', transportista: 'Transportista', cuadrilla: 'Cuadrilla', chofer: 'Chofer',
};

export const ESTADOS: Record<string, string> = {
  abierto: 'Recibiendo camiones', en_precio: 'Precio por aprobar', aprobado: 'Precio aprobado',
  registrada: 'Por aprobar', aprobada: 'Aprobada', recibida: 'Recibida', rechazada: 'Rechazada', anulada: 'Anulada',
  registrado: 'Por aprobar', pagado: 'Pagado', rechazado: 'Rechazado', anulado: 'Anulado', propuesto: 'Por aprobar',
};

export const MEDIOS: Record<string, string> = {
  transferencia: 'Transferencia', cheque: 'Cheque', efectivo: 'Efectivo', qr: 'QR', deposito: 'Depósito',
};

export const FORMAS_PAGO: Record<string, string> = { contado: 'Contado', credito: 'Crédito', anticipo: 'Con anticipo' };

export const CLASES_FIRMA: Record<string, string> = {
  soya_precio: 'Precio de soya', soya_ajuste: 'Ajuste de soya', compra: 'Compra', flete: 'Fletes', estiba: 'Estiba', pago: 'Pago',
};

export interface Yo {
  cargo: string | null; acceso: boolean; terceros: boolean; registra: boolean; fletes: boolean; paga: boolean; asigna_cargos: boolean;
}

export const SIN_ACCESO: Yo = { cargo: null, acceso: false, terceros: false, registra: false, fletes: false, paga: false, asigna_cargos: false };

export function leerYo(data: unknown): Yo {
  if (!data || typeof data !== 'object') return SIN_ACCESO;
  return { ...SIN_ACCESO, ...(data as Partial<Yo>) };
}

export const num = (v: unknown) => (v === null || v === undefined || v === '' ? 0 : Number(v));

export function kilos(n: number): string {
  return `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
}

/** Lee un número escrito como «1.234,5» o «1234.5». */
export function leerMonto(v: string | null): number | null {
  if (!v) return null;
  const t = v.trim().replace(/\s/g, '');
  const limpio = t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t;
  const n = Number(limpio);
  return Number.isFinite(n) ? n : null;
}
