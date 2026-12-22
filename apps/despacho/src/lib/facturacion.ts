/**
 * F3 · Control de facturación (A24): ventas nacionales, exportaciones y notas sin factura, cada una con su total, y la comparación
 * con el registro de facturas emitidas. Los datos salen de erp_facturacion; la comparación no se guarda.
 */
import { leerMonto, type Moneda } from './erp.ts';

export type ClaseFactura = 'nacional' | 'exportacion' | 'nota_con_factura' | 'nota_sin_factura';
export const CLASES_FACTURA: Record<ClaseFactura, string> = {
  nacional: 'Venta nacional', exportacion: 'Exportación', nota_con_factura: 'Nota local con factura', nota_sin_factura: 'Nota local sin factura',
};
export interface FilaFactura {
  id: string; clase: ClaseFactura; documento: string; factura: string | null; factura_fecha: string | null; nota_id: string | null; fecha: string; cliente: string; nit: string | null;
  moneda: Moneda; tc: number; kg: number | null; total: number; saldo: number | null; estado: 'emitida' | 'anulada'; acreditado: number; pedido: string | null;
}
export interface TotalClase { clase: ClaseFactura; moneda: Moneda; documentos: number; kg: number; total: number; acreditado: number }

/** Totales por clase y moneda. Las anuladas no suman; bolivianos y dólares no se mezclan. */
export function totalesFacturacion(filas: FilaFactura[]): TotalClase[] {
  const r = new Map<string, TotalClase>();
  for (const f of filas) {
    if (f.estado === 'anulada') continue;
    const k = `${f.clase}|${f.moneda}`;
    const t = r.get(k) ?? { clase: f.clase, moneda: f.moneda, documentos: 0, kg: 0, total: 0, acreditado: 0 };
    t.documentos += 1; t.kg += Number(f.kg ?? 0); t.total = redondo(t.total + Number(f.total)); t.acreditado = redondo(t.acreditado + Number(f.acreditado));
    r.set(k, t);
  }
  const orden = Object.keys(CLASES_FACTURA);
  return [...r.values()].sort((a, b) => orden.indexOf(a.clase) - orden.indexOf(b.clase) || a.moneda.localeCompare(b.moneda));
}
const redondo = (v: number) => Math.round(v * 100) / 100;
/** «F-001 » y «f-1» son la misma factura: sin espacios, mayúsculas ni ceros a la izquierda. */
export const claveFactura = (t: string) => t.toLowerCase().replace(/\s+/g, '').replace(/(^|[^0-9])0+(?=\d)/g, '$1');

export interface LineaRegistro { numero: string; importe: number | null }
/** Lista pegada desde el registro de facturas: número e importe por línea, separados por tabulación, punto y coma o dos espacios. */
export function leerRegistro(texto: string): { lineas: LineaRegistro[]; errores: string[] } {
  const lineas: LineaRegistro[] = []; const errores: string[] = [];
  texto.split(/\r?\n/).forEach((l, i) => {
    if (!l.trim()) return;
    const [numero = '', importe = ''] = l.trim().split(/\t+|;|\s{2,}/).map((x) => x.trim());
    const v = leerMonto(importe.replace(/^(bs\.?|usd|\$us|\$)\s*/i, ''));
    if (v === null) { if (!(i === 0 && !/\d/.test(importe))) errores.push(`Línea ${i + 1}: falta el importe o no se entiende.`); return; }
    if (!numero) { errores.push(`Línea ${i + 1}: falta el número.`); return; }
    lineas.push({ numero, importe: v });
  });
  return { lineas, errores };
}

export type TipoDiferencia = 'solo_erp' | 'solo_registro' | 'importe' | 'anulada' | 'repetida';
export const TIPOS_DIFERENCIA: Record<TipoDiferencia, string> = {
  solo_erp: 'Está en el ERP y no en el registro', solo_registro: 'Está en el registro y no en el ERP', importe: 'Importe distinto', anulada: 'Anulada en el ERP y vigente en el registro', repetida: 'Repetida en el registro',
};
export interface Diferencia { tipo: TipoDiferencia; numero: string; erp: number | null; registro: number | null; fila: FilaFactura | null }

/** Diferencias documento por documento. Las notas sin factura no se comparan: no deberían estar en el registro. */
export function compararFacturas(filas: FilaFactura[], registro: LineaRegistro[]): { coinciden: number; diferencias: Diferencia[] } {
  const erp = new Map<string, FilaFactura>();
  for (const f of filas) {
    if (!f.factura) continue;
    const k = claveFactura(f.factura);
    if (!erp.has(k) || erp.get(k)!.estado === 'anulada') erp.set(k, f);
  }
  const vistos = new Set<string>(); const diferencias: Diferencia[] = []; let coinciden = 0;
  for (const l of registro) {
    const k = claveFactura(l.numero); const f = erp.get(k) ?? null; const total = f ? Number(f.total) : null;
    const tipo: TipoDiferencia | null = vistos.has(k) ? 'repetida' : !f ? 'solo_registro' : f.estado === 'anulada' ? 'anulada' : Math.abs(total! - Number(l.importe)) >= 0.01 ? 'importe' : null;
    vistos.add(k);
    if (tipo) diferencias.push({ tipo, numero: l.numero, erp: total, registro: l.importe, fila: f }); else coinciden += 1;
  }
  for (const [k, f] of erp) if (!vistos.has(k) && f.estado === 'emitida') diferencias.push({ tipo: 'solo_erp', numero: f.factura!, erp: Number(f.total), registro: null, fila: f });
  return { coinciden, diferencias };
}
