/** Flujo comercial (V0): nombres y formatos de las condiciones y documentos comerciales del pedido. */

export const TERMINOS_PAGO = [
  { id: 'anticipado', nombre: 'Anticipado (100 %)' },
  { id: 'anticipo_y_saldo', nombre: 'Anticipo y saldo' },
  { id: 'credito', nombre: 'Crédito' },
  { id: 'contra_documentos', nombre: 'Contra documentos' },
] as const;
export type TerminosPago = (typeof TERMINOS_PAGO)[number]['id'];

export const MEDIOS_PAGO_COMERCIAL = [
  { id: 'transferencia', nombre: 'Transferencia bancaria' },
  { id: 'carta_credito', nombre: 'Carta de crédito' },
  { id: 'cheque', nombre: 'Cheque' },
  { id: 'efectivo', nombre: 'Efectivo' },
  { id: 'otro', nombre: 'Otro' },
] as const;

export const SEGUROS = [
  { id: 'comprador', nombre: 'Por cuenta del comprador' },
  { id: 'vendedor', nombre: 'Por cuenta del vendedor' },
  { id: 'no_aplica', nombre: 'No aplica' },
] as const;

export const TIPOS_DOCUMENTO_COMERCIAL = [
  { id: 'proforma', nombre: 'Proforma' },
  { id: 'contrato', nombre: 'Contrato' },
  { id: 'orden_compra', nombre: 'Orden de compra' },
  { id: 'aceptacion', nombre: 'Aceptación del cliente' },
  { id: 'anticipo', nombre: 'Comprobante de anticipo' },
  { id: 'otro', nombre: 'Otro documento' },
] as const;
export type TipoDocumentoComercial = (typeof TIPOS_DOCUMENTO_COMERCIAL)[number]['id'];
/** W4a · copia fija del PDF de la proforma que genera el sistema al emitir (no se sube a mano ni vale como constancia). */
export const TIPO_PROFORMA_EMITIDA = 'proforma_emitida';

export interface CondicionesPedido {
  precio_t: number;
  moneda: 'USD' | 'BOB';
  tipo_cambio: number | null;
  terminos_pago: TerminosPago;
  anticipo_pct: number | null;
  saldo_dias: number | null;
  medio_pago: string;
  seguro: string;
  tolerancia_pct: number | null;
  nota: string | null;
  actualizado_en: string;
}

export interface DocumentoComercial {
  id: string;
  tipo: TipoDocumentoComercial | typeof TIPO_PROFORMA_EMITIDA;
  descripcion: string | null;
  sha256: string;
  bytes: number;
  mime: string;
  subido_en: string;
  subido_por: string | null;
  anulado_en: string | null;
  motivo_anulacion: string | null;
}

const nombreDe = (lista: readonly { id: string; nombre: string }[], id: string | null | undefined) =>
  lista.find((x) => x.id === id)?.nombre ?? id ?? '—';
export const nombreTerminos = (id: string) => nombreDe(TERMINOS_PAGO, id);
export const nombreMedio = (id: string) => nombreDe(MEDIOS_PAGO_COMERCIAL, id);
export const nombreSeguro = (id: string) => nombreDe(SEGUROS, id);
export const nombreTipoDocumento = (id: string) => (id === TIPO_PROFORMA_EMITIDA ? 'Proforma emitida (PDF)' : nombreDe(TIPOS_DOCUMENTO_COMERCIAL, id));
export const esTipoDocumento = (v: string | null): v is TipoDocumentoComercial => TIPOS_DOCUMENTO_COMERCIAL.some((t) => t.id === v);

/** «USD 11.455» o «Bs 135.169,00» con separadores bolivianos. */
export function dinero(monto: number, moneda: 'USD' | 'BOB', decimales = 0): string {
  const n = monto.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
  return `${moneda === 'USD' ? 'USD' : 'Bs'} ${n}`;
}

/** Texto corto de la forma de pago: «Anticipado (100 %)», «30 % anticipo · saldo a 15 días». */
export function textoPago(c: Pick<CondicionesPedido, 'terminos_pago' | 'anticipo_pct' | 'saldo_dias'>): { principal: string; detalle: string | null } {
  switch (c.terminos_pago) {
    case 'anticipado':
      return { principal: 'Anticipado', detalle: '100 % antes del despacho' };
    case 'anticipo_y_saldo':
      return {
        principal: `${Number(c.anticipo_pct ?? 0).toLocaleString('es-BO')} % anticipo`,
        detalle: c.saldo_dias === 0 ? 'Saldo antes de cada embarque' : `Saldo a ${c.saldo_dias} días`,
      };
    case 'credito':
      return { principal: 'Crédito', detalle: `A ${c.saldo_dias} días` };
    default:
      return { principal: 'Contra documentos', detalle: null };
  }
}

/** «1,2 MB», «340 KB». */
export function tamanoArchivo(bytes: number): string {
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toLocaleString('es-BO', { maximumFractionDigits: 1 })} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}
