import type { Moneda } from './apertura.ts';

/** F2 · Ficha única del tercero. La base entrega partidas y operaciones; aquí se agrupan por pestaña y antigüedad. */
export type Partida = {
  unidad: string | null; rubro: string; lado: 'activo' | 'pasivo'; moneda: Moneda; origen_tipo: string; origen_id: string | null; documento: string | null; alias: string | null;
  fecha: string; vence: string | null; importe: number; saldo: number;
};
export type Operacion = {
  clase: 'factura' | 'cobro' | 'anticipo' | 'nota_credito' | 'compra' | 'liquidacion' | 'pago' | 'documento'; tipo: string; id: string; unidad: string | null; documento: string; detalle: string | null;
  fecha: string; vence: string | null; moneda: Moneda | null; importe: number | null; estado: string; archivo: string | null; quien: string | null; registrado_en: string;
};
export type Ficha = {
  id: string; nombre: string; documento: string | null; roles: string[]; corte: string; hora: string;
  saldos: { rubro: string; lado: 'activo' | 'pasivo'; moneda: Moneda; importe: number; vencido: number }[]; abiertas: Partida[]; operaciones: Operacion[];
};
export type MovimientoEstado = { n: number; fecha: string; tipo: string; id: string | null; documento: string; concepto: string; cargo: number | null; abono: number | null; saldo: number; unidad: string | null };

export const PESTANAS_FICHA = [
  ['resumen', 'Resumen'], ['estado', 'Estado de cuenta'], ['documentos', 'Documentos'], ['facturas', 'Facturas'], ['liquidaciones', 'Liquidaciones'], ['cobros', 'Cobros'], ['pagos', 'Pagos'],
  ['anticipos', 'Anticipos'], ['notas', 'Notas de crédito'], ['vencimientos', 'Vencimientos'], ['comprobantes', 'Comprobantes'], ['historial', 'Historial'], ['datos', 'Datos'],
] as const;
export type PestanaFicha = (typeof PESTANAS_FICHA)[number][0];

export const NOMBRE_CLASE: Record<Operacion['clase'], string> = {
  factura: 'Factura', cobro: 'Cobro', anticipo: 'Anticipo', nota_credito: 'Nota de crédito', compra: 'Compra', liquidacion: 'Liquidación', pago: 'Pago', documento: 'Saldo inicial',
};
const DOCUMENTOS: Operacion['clase'][] = ['factura', 'compra', 'liquidacion', 'nota_credito', 'documento'];

/** Operaciones de cada pestaña. «Facturas» junta las emitidas y las compras con número de factura; «Pagos» y «Cobros» no incluyen anticipos. */
export function operacionesDe(p: PestanaFicha, ops: Operacion[]): Operacion[] {
  switch (p) {
    case 'documentos': return ops.filter((o) => DOCUMENTOS.includes(o.clase));
    case 'facturas': return ops.filter((o) => o.clase === 'factura' || (o.clase === 'compra' && (o.detalle ?? '').startsWith('Factura ')));
    case 'liquidaciones': return ops.filter((o) => o.clase === 'liquidacion');
    case 'cobros': return ops.filter((o) => o.clase === 'cobro');
    case 'pagos': return ops.filter((o) => o.clase === 'pago');
    case 'anticipos': return ops.filter((o) => o.clase === 'anticipo');
    case 'notas': return ops.filter((o) => o.clase === 'nota_credito');
    case 'comprobantes': return ops.filter((o) => o.archivo);
    default: return ops;
  }
}

export const TRAMOS = ['Al día', '1 a 30 días', '31 a 60 días', '61 a 90 días', 'Más de 90 días', 'Sin fecha'] as const;
export type FilaAntiguedad = { rubro: string; moneda: Moneda; tramos: number[]; total: number };

/** Antigüedad de lo que falta cobrar y pagar, por concepto y moneda. Lo que no tiene vencimiento va en «Sin fecha». */
export function antiguedad(abiertas: Partida[], hoy: string): FilaAntiguedad[] {
  const filas: FilaAntiguedad[] = [];
  for (const p of abiertas) {
    if (p.rubro !== 'por_cobrar' && p.rubro !== 'por_pagar') continue;
    let f = filas.find((x) => x.rubro === p.rubro && x.moneda === p.moneda);
    if (!f) { f = { rubro: p.rubro, moneda: p.moneda, tramos: TRAMOS.map(() => 0), total: 0 }; filas.push(f); }
    const dias = p.vence ? Math.round((Date.parse(hoy) - Date.parse(p.vence)) / 86_400_000) : null;
    const i = dias === null ? 5 : dias <= 0 ? 0 : dias <= 30 ? 1 : dias <= 60 ? 2 : dias <= 90 ? 3 : 4;
    f.tramos[i] = Math.round((f.tramos[i]! + Number(p.saldo)) * 100) / 100;
    f.total = Math.round((f.total + Number(p.saldo)) * 100) / 100;
  }
  return filas.sort((a, b) => a.rubro.localeCompare(b.rubro) || a.moneda.localeCompare(b.moneda));
}
