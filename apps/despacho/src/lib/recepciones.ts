/** Recepción de soya en planta: cálculo del neto físico y del descuento comercial (mismo que en la base). */

export const HUMEDAD_BASE = 13;
export const IMPUREZAS_BASE = 1;

export interface Recepcion {
  id: string;
  tipo: 'soya' | 'aditivo';
  fecha: string;
  proveedor_id: string;
  producto_id: string;
  guia: string | null;
  placa: string;
  chofer: string | null;
  bruto_kg: number;
  tara_kg: number;
  neto_kg: number;
  humedad_pct: number;
  impurezas_pct: number | null;
  danado_pct: number | null;
  humedad_base: number;
  impurezas_base: number;
  descuento_kg: number;
  silo_id: string;
  lote_id: string;
  observaciones: string | null;
  anulada_en: string | null;
  motivo_anulacion: string | null;
  creado_en: string;
  proveedor?: { codigo: string; nombre: string; zona: string | null } | null;
  producto?: { nombre: string } | null;
  silo?: { codigo: string; nombre: string | null } | null;
  lote?: { codigo: string; saldo_kg: number; estado: string } | null;
}

/** Estado visible de una recepción: anulada, o el estado del lote (aditivos en cuarentena, liberados o rechazados). */
export function estadoRecepcion(r: Pick<Recepcion, 'tipo' | 'anulada_en' | 'lote'>): { texto: string; clase: 'gris' | 'verde' | 'oro' | 'rojo' } {
  if (r.anulada_en) return { texto: 'Anulada', clase: 'gris' };
  if (r.tipo === 'aditivo') {
    if (r.lote?.estado === 'rechazado') return { texto: 'Rechazado', clase: 'rojo' };
    if (r.lote?.estado !== 'liberado') return { texto: 'Cuarentena', clase: 'oro' };
    return { texto: 'Liberado', clase: 'verde' };
  }
  return { texto: 'Disponible', clase: 'verde' };
}

/** «Soya · Proveedor» o «Aditivo · Proveedor». */
export function origenRecepcion(r: Pick<Recepcion, 'tipo' | 'proveedor' | 'producto'>): string {
  return `${r.tipo === 'aditivo' ? r.producto?.nombre ?? 'Aditivo' : 'Soya'} · ${r.proveedor?.nombre ?? '—'}`;
}

/** Descuento comercial: Neto × (H − Hb)/(100 − Hb) + Neto × (I − Ib)/100; cada término solo sobre su base. */
export function descuentoComercial(netoKg: number, humedad: number, impurezas: number, hb = HUMEDAD_BASE, ib = IMPUREZAS_BASE): number {
  if (!(netoKg > 0)) return 0;
  const h = humedad > hb ? (netoKg * (humedad - hb)) / (100 - hb) : 0;
  const i = impurezas > ib ? (netoKg * (impurezas - ib)) / 100 : 0;
  return Math.round((h + i) * 10) / 10;
}

export const kg = (n: number | null | undefined) =>
  n == null || !Number.isFinite(n) ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
export const pct = (n: number | null | undefined) =>
  n == null || !Number.isFinite(Number(n)) ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;

/** «04/12 08:40» en hora de La Paz. */
export function fechaHora(iso: string): string {
  return new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })
    .format(new Date(iso)).replace(',', '');
}

/** Fecha y hora de La Paz para un campo datetime-local («2026-12-04T08:40»). */
export function ahoraLocal(ahora = new Date()): string {
  return new Date(ahora.getTime() - 4 * 3_600_000).toISOString().slice(0, 16);
}

/** Lo que escribe el usuario en datetime-local (hora de La Paz) → ISO con zona. */
export const isoDeLocal = (local: string) => `${local}:00-04:00`;

/** Select de la recepción con el proveedor del catálogo. */
export const SELECT_RECEPCION = '*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre), silo:silos(codigo, nombre), lote:lotes_producidos(codigo, saldo_kg, estado)';
