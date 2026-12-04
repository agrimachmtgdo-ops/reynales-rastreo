/** Recepción de soya en planta: cálculo del neto físico y del descuento comercial (mismo que en la base). */

export const HUMEDAD_BASE = 13;

/** Límites de la báscula y del humedímetro por tipo (igual que registrar_recepcion). */
export const limitesRecepcion = (tipo: 'soya' | 'aditivo') =>
  (tipo === 'soya' ? { brutoMin: 1000, humedadMin: 5 } : { brutoMin: 100, humedadMin: 2 });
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
  descuento_humedad_pct?: number | null;
  descuento_impurezas_pct?: number | null;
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

/** «Soya en grano industria · Proveedor» (el tipo de producto que llegó y quién lo trajo). */
export function origenRecepcion(r: Pick<Recepcion, 'tipo' | 'proveedor' | 'producto'>): string {
  return `${r.producto?.nombre ?? (r.tipo === 'aditivo' ? 'Aditivo' : 'Soya')} · ${r.proveedor?.nombre ?? '—'}`;
}

// ---------------------------------------------------------------------------
// Tabla de descuentos por tipo de producto (R1). Misma regla que la base
// (descuento_tabla): se aplica el rango con el «desde» más alto que no pase el
// valor; debajo del primero no hay descuento. Sin tabla: la fórmula de siempre
// para la soya y nada para los aditivos.
// ---------------------------------------------------------------------------
export type FactorDescuento = 'humedad' | 'impurezas';
export interface RangoDescuento { desde: number; pct: number }
export interface TablaDescuento { humedad: RangoDescuento[]; impurezas: RangoDescuento[]; humedadTope: number | null; impurezasTope: number | null }

export const TABLA_VACIA: TablaDescuento = { humedad: [], impurezas: [], humedadTope: null, impurezasTope: null };

/** Filas de descuentos_recepcion → tabla ordenada por «desde». */
export function armarTabla(filas: { factor: string; desde: number; descuento_pct: number }[] | null | undefined,
  humedadTope: number | null = null, impurezasTope: number | null = null): TablaDescuento {
  const de = (f: FactorDescuento) => (filas ?? []).filter((x) => x.factor === f)
    .map((x) => ({ desde: Number(x.desde), pct: Number(x.descuento_pct) })).sort((a, b) => a.desde - b.desde);
  return { humedad: de('humedad'), impurezas: de('impurezas'),
    humedadTope: humedadTope == null ? null : Number(humedadTope), impurezasTope: impurezasTope == null ? null : Number(impurezasTope) };
}

/** Rango que aplica al valor (o null si está debajo del primero o no hay tabla). */
export function rangoDe(rangos: RangoDescuento[], valor: number | null): { rango: RangoDescuento; hasta: number | null } | null {
  if (!rangos.length || valor == null) return null;
  const orden = [...rangos].sort((a, b) => a.desde - b.desde);
  let i = -1;
  orden.forEach((r, k) => { if (r.desde <= valor) i = k; });
  if (i < 0) return null;
  const sig = orden[i + 1];
  return { rango: orden[i]!, hasta: sig ? Math.round((sig.desde - 0.1) * 10) / 10 : null };
}

/** % de la tabla; null si no hay tabla para ese factor. */
export function pctTabla(rangos: RangoDescuento[], valor: number | null): number | null {
  if (!rangos.length) return null;
  return rangoDe(rangos, valor ?? 0)?.rango.pct ?? 0;
}

/** Descuento al proveedor (kg y % por factor), igual que registrar_recepcion. */
export function descuentoRecepcion(neto: number, humedad: number | null, impurezas: number | null, soya: boolean,
  tabla: TablaDescuento, hb = HUMEDAD_BASE, ib = IMPUREZAS_BASE): { kg: number; pctHumedad: number | null; pctImpurezas: number | null } {
  if (!(neto > 0)) return { kg: 0, pctHumedad: null, pctImpurezas: null };
  const ph = pctTabla(tabla.humedad, humedad);
  const pi = pctTabla(tabla.impurezas, impurezas);
  const h = ph != null ? (neto * ph) / 100 : soya && humedad != null && humedad > hb ? (neto * (humedad - hb)) / (100 - hb) : 0;
  const i = pi != null ? (neto * pi) / 100 : soya && impurezas != null && impurezas > ib ? (neto * (impurezas - ib)) / 100 : 0;
  return { kg: Math.round((h + i) * 10) / 10, pctHumedad: ph, pctImpurezas: pi };
}

const p1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });

/** «Rango 14,1–15,0 % → descuento 2,0 %», «Sin descuento hasta 13,0 %» o «Desde 16,0 % → descuento 3,5 %». */
export function textoRango(rangos: RangoDescuento[], valor: number | null): string {
  if (!rangos.length) return '';
  const orden = [...rangos].sort((a, b) => a.desde - b.desde);
  const r = valor == null ? null : rangoDe(orden, valor);
  if (!r) return `Sin descuento hasta ${p1(Math.round((orden[0]!.desde - 0.1) * 10) / 10)} %`;
  return r.hasta == null
    ? `Desde ${p1(r.rango.desde)} % → descuento ${p1(r.rango.pct)} %`
    : `Rango ${p1(r.rango.desde)}–${p1(r.hasta)} % → descuento ${p1(r.rango.pct)} %`;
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
export const SELECT_RECEPCION = '*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre, codigo), silo:silos(codigo, nombre), lote:lotes_producidos(codigo, saldo_kg, estado)';
