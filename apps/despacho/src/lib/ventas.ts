/**
 * ERP · E4a · Facturas de venta, notas de crédito y libro de ventas (cálculos puros, sin base de datos).
 * La factura es un documento propio que se une a las cuotas de Cobranzas: nunca crea deuda nueva.
 */
import type { Moneda } from './cobranzas';
import { centavos } from './centavos.ts';

export type TipoDocumento = 'factura' | 'nota_credito';
export type EstadoDocumento = 'vigente' | 'por_aprobar' | 'aprobada' | 'rechazada' | 'anulada';
export type MotivoNota = 'merma' | 'precio' | 'calidad' | 'devolucion' | 'error' | 'otro';

export const MOTIVOS_NOTA: { id: MotivoNota; nombre: string }[] = [
  { id: 'merma', nombre: 'Merma o diferencia de peso' },
  { id: 'precio', nombre: 'Diferencia de precio' },
  { id: 'calidad', nombre: 'Calidad' },
  { id: 'devolucion', nombre: 'Devolución' },
  { id: 'error', nombre: 'Error en la factura' },
  { id: 'otro', nombre: 'Otro (explíquelo en la nota)' },
];
export const NOMBRE_MOTIVO = Object.fromEntries(MOTIVOS_NOTA.map((m) => [m.id, m.nombre])) as Record<MotivoNota, string>;

export const ESTADO_DOCUMENTO: Record<EstadoDocumento, { texto: string; tono: 'verde' | 'ambar' | 'rojo' | 'gris' }> = {
  vigente: { texto: 'Vigente', tono: 'verde' },
  por_aprobar: { texto: 'Por aprobar', tono: 'ambar' },
  aprobada: { texto: 'Aprobada', tono: 'verde' },
  rechazada: { texto: 'Rechazada', tono: 'gris' },
  anulada: { texto: 'Anulada', tono: 'gris' },
};

export interface FilaLibro {
  id: string; tipo: TipoDocumento; numero: string; fecha: string; cliente_id: string; cliente: string;
  pedido_id: string | null; pedido_codigo: string | null; moneda: Moneda; monto: number; tc: number; monto_bs: number;
  dex_numero: string | null; dex_fecha: string | null; estado: EstadoDocumento; origen: 'sistema' | 'cuota' | 'migracion';
  factura_id: string | null; factura_numero: string | null; motivo: MotivoNota | null; a_favor: number;
  saldo: number | null; vence_el: string | null; nota: string | null; archivo_ruta: string | null;
  registrado_por: string | null; anulado_motivo: string | null;
}

const n = (v: unknown) => (v === null || v === undefined ? 0 : Number(v));
const nn = (v: unknown) => (v === null || v === undefined ? null : Number(v));

export function leerLibro(data: unknown): FilaLibro[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as FilaLibro), monto: n(r.monto), tc: n(r.tc), monto_bs: n(r.monto_bs), a_favor: n(r.a_favor), saldo: nn(r.saldo),
  }));
}

/** ¿El documento suma en el libro? Las facturas vigentes y las notas aprobadas; lo anulado, rechazado o por aprobar se ve pero no suma. */
export const sumaEnLibro = (d: Pick<FilaLibro, 'tipo' | 'estado'>) =>
  (d.tipo === 'factura' && d.estado === 'vigente') || (d.tipo === 'nota_credito' && d.estado === 'aprobada');

export interface TotalLibro { moneda: Moneda; facturado: number; facturas: number; notas: number; cantidadNotas: number; neto: number; netoBs: number }

/** Totales del libro por moneda: facturado, notas de crédito aprobadas y venta neta (con su equivalente en Bs). */
export function totalesLibro(filas: FilaLibro[]): TotalLibro[] {
  const por = new Map<Moneda, TotalLibro>();
  for (const d of filas) {
    if (!sumaEnLibro(d)) continue;
    const t = por.get(d.moneda) ?? { moneda: d.moneda, facturado: 0, facturas: 0, notas: 0, cantidadNotas: 0, neto: 0, netoBs: 0 };
    if (d.tipo === 'factura') { t.facturado += d.monto; t.facturas += 1; t.neto += d.monto; t.netoBs += d.monto_bs; }
    else { t.notas += d.monto; t.cantidadNotas += 1; t.neto -= d.monto; t.netoBs -= d.monto_bs; }
    por.set(d.moneda, t);
  }
  const redondo = (x: number) => Math.round(x * 100) / 100;
  return [...por.values()]
    .map((t) => ({ ...t, facturado: redondo(t.facturado), notas: redondo(t.notas), neto: redondo(t.neto), netoBs: redondo(t.netoBs) }))
    .sort((a, b) => (a.moneda === 'USD' ? -1 : 1) - (b.moneda === 'USD' ? -1 : 1));
}

export interface CuotaFactura { id: string; numero: number; monto: number; termino: string; vence_el: string | null; toneladas: number | null; saldo: number }
export interface DocumentoPedido {
  id: string; tipo: TipoDocumento; numero: string; fecha: string; moneda: Moneda; monto: number; estado: EstadoDocumento;
  origen: string; dex_numero: string | null; dex_fecha: string | null; factura_id: string | null; motivo: MotivoNota | null;
  a_favor: number; nota: string | null; archivo_ruta: string | null; registrado_por: string | null; anulado_motivo: string | null;
  cuotas: CuotaFactura[]; envios: number[];
}
export interface EnvioPedido {
  id: string; numero: number; toneladas: number; estado: string; despachado: number;
  factura_mision: string | null; dex_mision: string | null; factura: string | null;
}

export function leerFacturasPedido(data: unknown): { documentos: DocumentoPedido[]; envios: EnvioPedido[] } | null {
  if (!data || typeof data !== 'object') return null;
  const d = data as { documentos?: Record<string, unknown>[]; envios?: Record<string, unknown>[] };
  return {
    documentos: (d.documentos ?? []).map((x) => ({
      ...(x as unknown as DocumentoPedido), monto: n(x.monto), a_favor: n(x.a_favor),
      cuotas: ((x.cuotas ?? []) as Record<string, unknown>[]).map((q) => ({
        ...(q as unknown as CuotaFactura), numero: n(q.numero), monto: n(q.monto), saldo: n(q.saldo), toneladas: nn(q.toneladas),
      })),
      envios: ((x.envios ?? []) as unknown[]).map(Number),
    })),
    envios: (d.envios ?? []).map((e) => ({
      ...(e as unknown as EnvioPedido), numero: n(e.numero), toneladas: n(e.toneladas), despachado: n(e.despachado),
    })),
  };
}

/** Cifras de la cabecera de «Facturas del pedido». */
export function resumenFacturasPedido(valor: number, documentos: DocumentoPedido[], porFacturar: number, envios: EnvioPedido[]) {
  const vigentes = documentos.filter((d) => d.tipo === 'factura' && d.estado === 'vigente');
  const facturado = Math.round(vigentes.reduce((s, d) => s + d.monto, 0) * 100) / 100;
  const notas = Math.round(documentos.filter((d) => d.tipo === 'nota_credito' && d.estado === 'aprobada').reduce((s, d) => s + d.monto, 0) * 100) / 100;
  const despachado = Math.round(envios.reduce((s, e) => s + e.despachado, 0) * 1000) / 1000;
  const sinFactura = envios.filter((e) => e.despachado > 0 && !e.factura);
  return {
    valor, facturado, facturas: vigentes.length, notas, porFacturar: Math.round(porFacturar * 100) / 100, despachado,
    enviosSinFactura: sinFactura.length, toneladasSinFactura: Math.round(sinFactura.reduce((s, e) => s + e.despachado, 0) * 1000) / 1000,
    /** Control: lo facturado más lo que falta facturar es el valor de las cuotas del pedido. */
    cuadra: centavos(facturado) + centavos(porFacturar) === centavos(valor),
  };
}

/** Monto sugerido al registrar una factura: lo despachado sin factura a precio del pedido, sin pasar lo que falta facturar. */
export function montoSugerido(envios: EnvioPedido[], elegidos: string[], precio: number | null, porFacturar: number): number | null {
  if (!precio) return null;
  const t = envios.filter((e) => elegidos.includes(e.id)).reduce((s, e) => s + (e.despachado > 0 ? e.despachado : e.toneladas), 0);
  if (t <= 0) return null;
  return Math.min(Math.round(t * precio * 100) / 100, Math.round(porFacturar * 100) / 100);
}

/** Lo que queda de una factura para notas de crédito (descontando las aprobadas y las por aprobar). */
export function disponibleNota(factura: Pick<DocumentoPedido, 'id' | 'monto'>, notas: Pick<DocumentoPedido, 'factura_id' | 'monto' | 'estado' | 'tipo'>[]): number {
  const usado = notas.filter((x) => x.tipo === 'nota_credito' && x.factura_id === factura.id && (x.estado === 'aprobada' || x.estado === 'por_aprobar'))
    .reduce((s, x) => s + x.monto, 0);
  return Math.max(Math.round((factura.monto - usado) * 100) / 100, 0);
}

/** Primer y último día de un mes AAAA-MM. */
export function rangoMes(mes: string): { desde: string; hasta: string } | null {
  const m = /^(\d{4})-(\d{2})$/.exec(mes);
  if (!m) return null;
  const a = Number(m[1]); const mm = Number(m[2]);
  if (mm < 1 || mm > 12) return null;
  const ultimo = new Date(Date.UTC(a, mm, 0)).getUTCDate();
  return { desde: `${m[1]}-${m[2]}-01`, hasta: `${m[1]}-${m[2]}-${String(ultimo).padStart(2, '0')}` };
}
