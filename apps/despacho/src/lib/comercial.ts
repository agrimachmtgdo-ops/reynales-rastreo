/** Flujo comercial (V0): nombres y formatos de las condiciones y documentos comerciales del pedido. */

export const TERMINOS_PAGO = [
  { id: 'anticipado', nombre: 'Anticipado (100 %)' },
  { id: 'anticipo_y_saldo', nombre: 'Anticipo y saldo' },
  { id: 'credito', nombre: 'Crédito' },
  { id: 'contra_documentos', nombre: 'Contra documentos' },
] as const;
export type TerminosPago = (typeof TERMINOS_PAGO)[number]['id'];

/** O2 · Desde cuándo corren los días del saldo (cotizaciones.saldo_desde). */
export const SALDO_DESDE = [
  { id: 'factura', nombre: 'Fecha de factura' },
  { id: 'documento_transporte', nombre: 'Fecha del B/L o documento de transporte' },
  { id: 'llegada_destino', nombre: 'Llegada a destino' },
] as const;
export type SaldoDesde = (typeof SALDO_DESDE)[number]['id'];

/** F3 · Cuándo se paga el anticipo (cotizaciones.anticipo_vence). */
export const ANTICIPO_VENCE = [
  { id: 'antes_despacho', nombre: 'Antes del despacho' },
  { id: 'dias_desde', nombre: 'A días hábiles' },
  { id: 'fecha', nombre: 'Fecha fija' },
] as const;
export type AnticipoVence = (typeof ANTICIPO_VENCE)[number]['id'];
/** F3 · Desde cuándo corre el plazo del anticipo. */
export const ANTICIPO_DESDE = [
  { id: 'firma_contrato', nombre: 'Firma del contrato', texto: 'desde la firma del contrato' },
  { id: 'emision_proforma', nombre: 'Emisión de la proforma', texto: 'desde la emisión de la proforma' },
] as const;
export type AnticipoDesde = (typeof ANTICIPO_DESDE)[number]['id'];

/** F3 · Monto de cada parte: anticipo redondeado a centavos y saldo = total − anticipo (suman exacto). */
export function partesPago(total: number, anticipoPct: number | null | undefined): { anticipo: number; saldo: number } {
  const anticipo = Math.round(total * Number(anticipoPct ?? 0)) / 100;
  return { anticipo, saldo: Math.round((total - anticipo) * 100) / 100 };
}

/** F3 · «en 5 días hábiles desde la firma del contrato», «antes del despacho», «hasta el 20/12/2026» (vacío = dato anterior). */
export function textoPlazoAnticipo(c: { anticipo_vence?: string | null; anticipo_plazo_dias?: number | null; anticipo_desde?: string | null; anticipo_fecha?: string | null }): string {
  switch (c.anticipo_vence) {
    case 'antes_despacho': return 'antes del despacho';
    case 'dias_desde': {
      const n = Number(c.anticipo_plazo_dias ?? 0);
      const desde = ANTICIPO_DESDE.find((x) => x.id === c.anticipo_desde)?.texto ?? '';
      return `en ${n} ${n === 1 ? 'día hábil' : 'días hábiles'}${desde ? ` ${desde}` : ''}`;
    }
    case 'fecha': {
      const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(c.anticipo_fecha ?? '');
      return m ? `hasta el ${m[3]}/${m[2]}/${m[1]}` : '';
    }
    default: return '';
  }
}

/** O2 · ¿Hay saldo con días que contar? (anticipo y saldo con días > 0, o crédito). */
export function saldoConDias(terminos: string, saldoDias: number | null | undefined): boolean {
  return terminos === 'credito' || (terminos === 'anticipo_y_saldo' && (saldoDias ?? 0) > 0);
}

/** O2 · «desde la fecha del B/L»; en reglas no marítimas, «desde la fecha del documento de transporte». */
export function textoSaldoDesde(desde: string | null | undefined, maritima: boolean): string {
  switch (desde) {
    case 'factura': return 'desde la fecha de factura';
    case 'documento_transporte': return maritima ? 'desde la fecha del B/L' : 'desde la fecha del documento de transporte';
    case 'llegada_destino': return 'desde la llegada a destino';
    default: return '';
  }
}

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
  /** F3 · Plazo, punto de partida y medio de cada parte (vacío = dato anterior). */
  anticipo_vence?: AnticipoVence | null;
  anticipo_plazo_dias?: number | null;
  anticipo_desde?: AnticipoDesde | null;
  anticipo_fecha?: string | null;
  anticipo_medio?: string | null;
  saldo_medio?: string | null;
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
export function textoPago(c: Pick<CondicionesPedido, 'terminos_pago' | 'anticipo_pct' | 'saldo_dias'> & { saldo_desde?: string | null; maritima?: boolean }): { principal: string; detalle: string | null } {
  const desde = textoSaldoDesde(c.saldo_desde, !!c.maritima);
  const conDesde = desde ? ` ${desde}` : '';
  switch (c.terminos_pago) {
    case 'anticipado':
      return { principal: 'Anticipado', detalle: '100 % antes del despacho' };
    case 'anticipo_y_saldo':
      return {
        principal: `${Number(c.anticipo_pct ?? 0).toLocaleString('es-BO')} % anticipo`,
        detalle: c.saldo_dias === 0 ? 'Saldo antes de cada embarque' : `Saldo a ${c.saldo_dias} días${conDesde}`,
      };
    case 'credito':
      return { principal: 'Crédito', detalle: `A ${c.saldo_dias} días${conDesde}` };
    default:
      return { principal: 'Contra documentos', detalle: null };
  }
}

/** «1,2 MB», «340 KB». */
export function tamanoArchivo(bytes: number): string {
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toLocaleString('es-BO', { maximumFractionDigits: 1 })} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}
