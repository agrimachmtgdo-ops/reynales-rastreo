/**
 * F4 · Compras hasta el pago. La deuda, los pagos y los anticipos salen de la base (20280503000100_f4_compras_acopio.sql);
 * aquí se ordenan los avisos, los filtros y los totales. Lo recibido sin precio se cuenta en kilos y nunca en dinero.
 */
import type { Moneda } from './erp.ts';
import { centavos, deCentavos } from './centavos.ts';

export type TipoObligacion = 'soya' | 'compra' | 'flete' | 'estiba';
export interface Obligacion {
  tipo: TipoObligacion; id: string; documento: string; tercero_id: string; tercero: string; detalle: string | null; fecha: string; estado: string; moneda: Moneda | null;
  recibido_kg: number | null; descuento_kg: number | null; pendiente_kg: number | null; importe: number | null; deuda: number | null; anticipos: number; pagado: number; saldo: number;
  docs: number; docs_monto: number | null; docs_otra_moneda: boolean; docs_numeros: string | null; factura_recepcion: string | null; vence: string | null;
  revisar_el: string | null; ref_moneda: Moneda | null; estimado: number | null; precio_propuesto: boolean;
}
export interface DocProveedor {
  id: string; tipo: keyof typeof TIPOS_DOC; numero: string; autorizacion: string | null; fecha: string; moneda: Moneda; monto: number; nota: string | null; quien: string | null; en: string; anulado_en: string | null; motivo: string | null;
}
export interface FichaObligacion extends Omit<Obligacion, 'docs'> {
  docs: DocProveedor[]; facturas_recepcion: string[]; origen_id: string | null; revisar_el: string | null; ref_precio_t: number | null; ref_moneda: Moneda | null; ref_fuente: string | null;
  partes: { id: string; numero: number; kilos: number; estado: string; rechazada: boolean; moneda: Moneda | null; precio_t: number | null; monto: number | null }[];
}
export const TIPOS_DOC = { factura: 'Factura', liquidacion: 'Liquidación', recibo: 'Recibo', retencion: 'Retención' } as const;
export const TIPOS_OBLIGACION: Record<TipoObligacion, string> = { soya: 'Soya', compra: 'Insumos y servicios', flete: 'Fletes', estiba: 'Estiba' };
export const FILTROS_RECORRIDO: [string, string][] = [['', 'Todas'], ['sin_precio', 'Sin precio aprobado'], ['por_recibir', 'Por recibir o aprobar'], ['por_pagar', 'Con saldo por pagar'], ['sin_documento', 'Con deuda y sin documento'], ['difiere', 'Documento con otro importe'], ['pagada', 'Pagadas']];

const n = (v: unknown) => Number(v ?? 0);
/** Lo que el documento del proveedor dice de más (+) o de menos (−) que la deuda reconocida. Null si no se puede comparar. */
export function diferenciaDocs(o: Pick<Obligacion, 'docs_monto' | 'docs_otra_moneda' | 'deuda'>): number | null {
  if (o.docs_monto === null || o.docs_otra_moneda || o.deuda === null) return null;
  return deCentavos(centavos(o.docs_monto) - centavos(o.deuda));
}
export const sinDocumento = (o: Obligacion) => n(o.deuda) > 0 && n(o.docs) === 0 && !o.factura_recepcion;

export interface AvisoCompra { texto: string; grave: boolean }
/** Lo que alguien tiene que resolver, de lo más urgente a lo informativo. */
export function avisosCompra(o: Obligacion, hoy: string, dinero: (v: number, m: Moneda) => string): AvisoCompra[] {
  const a: AvisoCompra[] = [];
  const dif = diferenciaDocs(o);
  if (n(o.saldo) > 0 && o.vence && o.vence < hoy) a.push({ texto: 'Pago vencido', grave: true });
  if (o.pendiente_kg !== null && o.revisar_el && o.revisar_el < hoy) a.push({ texto: 'Revisión de precio atrasada', grave: true });
  if (o.deuda !== null && n(o.saldo) < 0 && o.moneda) a.push({ texto: `Pagado de más: ${dinero(-n(o.saldo), o.moneda)}`, grave: true });
  if (dif && o.moneda) a.push({ texto: `Documento por ${dinero(Math.abs(dif), o.moneda)} ${dif > 0 ? 'más' : 'menos'}`, grave: true });
  if (o.precio_propuesto) a.push({ texto: 'Precio por aprobar', grave: false });
  else if (o.pendiente_kg !== null && n(o.pendiente_kg) > 0) a.push({ texto: 'Sin precio', grave: false });
  if (sinDocumento(o)) a.push({ texto: 'Falta el documento del proveedor', grave: false });
  return a;
}

export function filtrarRecorrido(filas: Obligacion[], f: { q?: string; tipo?: string; estado?: string }): Obligacion[] {
  const limpio = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const q = limpio(f.q?.trim() ?? '');
  return filas.filter((o) => {
    if (q && !limpio(`${o.documento} ${o.tercero} ${o.detalle ?? ''} ${o.docs_numeros ?? ''} ${o.factura_recepcion ?? ''}`).includes(q)) return false;
    if (f.tipo && f.tipo !== o.tipo) return false;
    switch (f.estado) {
      case 'sin_precio': return o.pendiente_kg !== null;
      case 'por_recibir': return o.tipo !== 'soya' && o.deuda === null;
      case 'por_pagar': return n(o.saldo) > 0;
      case 'sin_documento': return sinDocumento(o);
      case 'difiere': return !!diferenciaDocs(o);
      case 'pagada': return n(o.deuda) > 0 && n(o.saldo) === 0;
      default: return true;
    }
  });
}

/** Totales por moneda, en centavos enteros. Los kilos pendientes van aparte: no tienen importe. */
export function totalesRecorrido(filas: Obligacion[]) {
  const t: Partial<Record<Moneda, { deuda: number; anticipos: number; pagado: number; saldo: number }>> = {};
  let recibido = 0, pendiente = 0;
  for (const o of filas) {
    recibido += n(o.recibido_kg); pendiente += n(o.pendiente_kg);
    if (!o.moneda) continue;
    const m = (t[o.moneda] ??= { deuda: 0, anticipos: 0, pagado: 0, saldo: 0 });
    m.deuda += centavos(n(o.deuda)); m.anticipos += centavos(n(o.anticipos)); m.pagado += centavos(n(o.pagado)); m.saldo += centavos(n(o.saldo));
  }
  for (const m of Object.values(t)) for (const k of ['deuda', 'anticipos', 'pagado', 'saldo'] as const) m[k] = deCentavos(m[k]);
  return { recibido, pendiente, porMoneda: t };
}
