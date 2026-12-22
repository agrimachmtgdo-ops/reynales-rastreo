/**
 * F4 · Compras hasta el pago. La deuda, los pagos y los anticipos salen de la base (20280505000100_f4_compras_acopio.sql);
 * aquí se ordenan los avisos, los filtros y los totales. Lo recibido sin precio se cuenta en kilos y nunca en dinero.
 */
import type { Moneda } from './erp.ts';
import { centavos, deCentavos } from './centavos.ts';

export type TipoObligacion = 'soya' | 'compra' | 'flete' | 'estiba';
export interface Obligacion {
  tipo: TipoObligacion; id: string; documento: string; tercero_id: string; tercero: string; detalle: string | null; fecha: string; estado: string; moneda: Moneda | null;
  recibido_kg: number | null; descuento_kg: number | null; pendiente_kg: number | null; importe: number | null; deuda: number | null; anticipos: number; pagado: number; saldo: number;
  docs: number; docs_monto: number | null; docs_otra_moneda: boolean; docs_numeros: string | null; docs_tipos: TipoDoc[]; factura_recepcion: string | null; vence: string | null;
  revisar_el: string | null; ref_moneda: Moneda | null; estimado: number | null; precio_propuesto: boolean;
}
export interface DocProveedor {
  id: string; tipo: TipoDoc; numero: string; cuf: string | null; autorizacion: string | null; sin_codigo: keyof typeof SIN_CODIGO | null; fecha: string; moneda: Moneda; monto: number; nota: string | null; quien: string | null;
  anulado_en: string | null; motivo: string | null;
}
/** Un documento visto desde una obligación: `asignado` es lo que la respalda a ella; `pendiente`, lo que al documento le falta distribuir. */
export interface DocAsignado extends DocProveedor { asignado: number; pendiente: number; en: string }
export interface DocLista extends Omit<DocProveedor, 'quien' | 'nota'> { tercero_id: string; tercero: string; asignado: number; pendiente: number; obligaciones: string[] }
export interface FichaDoc extends Omit<DocProveedor, 'motivo'> {
  tercero_id: string; tercero: string; asignado: number; pendiente: number; anulado_motivo: string | null; anulo: string | null; corrige_a: string | null; corregido_en: string | null; registrado_en: string;
  obligaciones: { tipo: TipoObligacion; id: string; documento: string; detalle: string | null; fecha: string; moneda: Moneda | null; importe: number | null; deuda: number | null; saldo: number; asignado: number | null; otros: number | null }[];
  cambios: { obligacion: string; monto: number; asignado_en: string; asigno: string | null; quitado_en: string | null; quito: string | null; motivo: string | null; anulada: boolean }[];
}
export interface FichaObligacion extends Omit<Obligacion, 'docs'> {
  docs: DocAsignado[]; facturas_recepcion: string[]; origen_id: string | null; revisar_el: string | null; ref_precio_t: number | null; ref_moneda: Moneda | null; ref_fuente: string | null;
  partes: { id: string; numero: number; kilos: number; estado: string; rechazada: boolean; moneda: Moneda | null; precio_t: number | null; monto: number | null }[];
  historial: { accion: keyof typeof ACCIONES_PRECIO; kilos: number | null; moneda: Moneda | null; precio_t: number | null; monto: number | null; detalle: string | null; quien: string | null; en: string }[];
}
export const TIPOS_DOC = { factura: 'Factura', liquidacion: 'Liquidación', recibo: 'Recibo', retencion: 'Retención' } as const;
export type TipoDoc = keyof typeof TIPOS_DOC;
export const SIN_CODIGO = { manual: 'Factura manual', exterior: 'Factura del exterior', pendiente: 'CUF pendiente de completar' } as const;
export const ACCIONES_PRECIO = { parte: 'Parte separada', propuesto: 'Precio propuesto', rechazado: 'Precio rechazado', aprobado: 'Precio aprobado', referencia: 'Precio de referencia', otro: 'Cambio' } as const;
/** Cómo se identifica un documento, de lo más fuerte a lo más débil. */
export const identificacion = (d: Pick<DocProveedor, 'cuf' | 'autorizacion' | 'sin_codigo'>) =>
  d.cuf ? `CUF ${d.cuf.slice(0, 8)}…${d.cuf.slice(-6)}` : d.autorizacion ? `Autorización ${d.autorizacion}` : d.sin_codigo ? SIN_CODIGO[d.sin_codigo] : null;

/**
 * Matriz propuesta de respaldo por operación (22-dic-2026). NO está validada por Gerencia ni Contabilidad: solo produce avisos y no
 * impide registrar, aprobar ni pagar. `acepta` son las combinaciones que cierran el respaldo; basta una.
 */
export const MATRIZ_DOCUMENTOS: { operacion: string; aplica?: (o: Pick<Obligacion, 'tipo' | 'detalle'>) => boolean; acepta: TipoDoc[][]; obligatorio: string; alternativo: string; excepcion: string }[] = [
  { operacion: 'Compra de materia prima', aplica: (o) => o.tipo === 'soya', acepta: [['factura'], ['liquidacion']], obligatorio: 'Recepción pesada, análisis de calidad y precio aprobado. Factura del proveedor.', alternativo: 'Liquidación firmada, con su retención si el proveedor no factura.', excepcion: 'Pago antes de recibir la factura, con fecha límite.' },
  { operacion: 'Liquidación agrícola', acepta: [['liquidacion']], obligatorio: 'Liquidación firmada por el productor, con kilos, descuentos y precio.', alternativo: 'Factura del productor, o recibo con su retención.', excepcion: 'Firma pendiente del productor.' },
  { operacion: 'Compra de insumos', aplica: (o) => o.tipo === 'compra' && !esServicio(o), acepta: [['factura'], ['recibo', 'retencion']], obligatorio: 'Recepción conforme y factura.', alternativo: 'Recibo con su retención.', excepcion: 'Compra menor sin factura.' },
  { operacion: 'Servicios', aplica: (o) => o.tipo === 'compra' && esServicio(o), acepta: [['factura'], ['recibo', 'retencion']], obligatorio: 'Conformidad del área y factura.', alternativo: 'Recibo con su retención.', excepcion: 'Pago por avance sin factura final.' },
  { operacion: 'Fletes', aplica: (o) => o.tipo === 'flete', acepta: [['factura'], ['liquidacion'], ['recibo', 'retencion']], obligatorio: 'Viaje entregado y liquidación aprobada. Factura del transportista.', alternativo: 'Liquidación firmada, o recibo con su retención.', excepcion: 'Entrega sin constancia del cliente.' },
  { operacion: 'Estiba', aplica: (o) => o.tipo === 'estiba', acepta: [['liquidacion'], ['recibo'], ['factura']], obligatorio: 'Liquidación semanal aprobada y recibo firmado por la cuadrilla.', alternativo: 'Factura, si la cuadrilla factura.', excepcion: 'Firma del jefe de cuadrilla pendiente.' },
  { operacion: 'Anticipos', acepta: [], obligatorio: 'Solicitud aprobada y comprobante del pago. No lleva factura.', alternativo: 'Recibo firmado por quien recibe.', excepcion: 'Anticipo nuevo con uno anterior sin aplicar.' },
];
function esServicio(o: Pick<Obligacion, 'detalle'>) { return /^servicio/i.test(o.detalle ?? ''); }

export const TIPOS_OBLIGACION: Record<TipoObligacion, string> = { soya: 'Soya', compra: 'Insumos y servicios', flete: 'Fletes', estiba: 'Estiba' };
export const FILTROS_RECORRIDO: [string, string][] = [['', 'Todas'], ['sin_precio', 'Sin precio aprobado'], ['por_recibir', 'Por recibir o aprobar'], ['por_pagar', 'Con saldo por pagar'], ['sin_documento', 'Con deuda y sin documento'], ['difiere', 'Respaldo con otro importe'], ['pagada', 'Pagadas']];

const n = (v: unknown) => Number(v ?? 0);
/** Lo que el documento del proveedor dice de más (+) o de menos (−) que la deuda reconocida. Null si no se puede comparar. */
export function diferenciaDocs(o: Pick<Obligacion, 'docs_monto' | 'docs_otra_moneda' | 'deuda'>): number | null {
  if (o.docs_monto === null || o.docs_otra_moneda || o.deuda === null) return null;
  return deCentavos(centavos(o.docs_monto) - centavos(o.deuda));
}
export const sinDocumento = (o: Obligacion) => n(o.deuda) > 0 && n(o.docs) === 0 && !o.factura_recepcion;

/** Con la matriz propuesta: qué falta para cerrar el respaldo de una deuda. Null si está completo o si ya se avisa «Sin documento». */
export function respaldoIncompleto(o: Pick<Obligacion, 'tipo' | 'detalle' | 'deuda' | 'docs_tipos' | 'factura_recepcion'>): string | null {
  if (n(o.deuda) <= 0 || o.docs_tipos.length === 0 || o.factura_recepcion) return null;
  const regla = MATRIZ_DOCUMENTOS.find((r) => r.aplica?.(o));
  if (!regla || regla.acepta.some((c) => c.every((t) => o.docs_tipos.includes(t)))) return null;
  return `Falta ${regla.acepta.map((c) => c.map((t) => TIPOS_DOC[t].toLowerCase()).join(' con ')).join(' o ')}`;
}

/** Las casillas del reparto: solo las que llevan importe. */
export const partesReparto = (filas: { obligacion: string | null; monto: number | null }[]) => filas.flatMap((x) => {
  const [tipo, id] = (x.obligacion ?? '').split(':');
  return tipo && id && x.monto ? [{ tipo, id, monto: x.monto }] : [];
});

export interface AvisoCompra { texto: string; grave: boolean }
/** Lo que alguien tiene que resolver, de lo más urgente a lo informativo. */
export function avisosCompra(o: Obligacion, hoy: string, dinero: (v: number, m: Moneda) => string): AvisoCompra[] {
  const a: AvisoCompra[] = [];
  const dif = diferenciaDocs(o);
  if (n(o.saldo) > 0 && o.vence && o.vence < hoy) a.push({ texto: 'Pago vencido', grave: true });
  if (o.pendiente_kg !== null && o.revisar_el && o.revisar_el < hoy) a.push({ texto: 'Revisión de precio atrasada', grave: true });
  if (o.deuda !== null && n(o.saldo) < 0 && o.moneda) a.push({ texto: `Pagado de más: ${dinero(-n(o.saldo), o.moneda)}`, grave: true });
  if (dif && o.moneda) a.push(dif > 0 ? { texto: `Respaldo de más: ${dinero(dif, o.moneda)}`, grave: true } : { texto: `Falta respaldar ${dinero(-dif, o.moneda)}`, grave: false });
  if (o.precio_propuesto) a.push({ texto: 'Precio por aprobar', grave: false });
  else if (o.pendiente_kg !== null && n(o.pendiente_kg) > 0) a.push({ texto: 'Sin precio', grave: false });
  if (sinDocumento(o)) a.push({ texto: 'Sin documento', grave: false });
  const falta = respaldoIncompleto(o);
  if (falta) a.push({ texto: falta, grave: false });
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
