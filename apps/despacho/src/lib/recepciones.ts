/** Recepción de soya en planta: cálculo del neto físico y del descuento comercial (mismo que en la base). */

export const HUMEDAD_BASE = 13;

/** Peso bruto máximo en la báscula de recepción (igual que registrar_entrada_recepcion y el CHECK de la tabla). */
export const BRUTO_MAX_RECEPCION = 70000;

/** Límites de la báscula y del humedímetro por tipo (igual que registrar_recepcion). */
export const limitesRecepcion = (tipo: 'soya' | 'aditivo') =>
  (tipo === 'soya' ? { brutoMin: 1000, brutoMax: BRUTO_MAX_RECEPCION, humedadMin: 5 } : { brutoMin: 100, brutoMax: BRUTO_MAX_RECEPCION, humedadMin: 2 });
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
  /** en_planta = pesó la entrada y espera la tara (sin neto ni lote); cerrada = con tara, neto y lote. */
  estado?: 'en_planta' | 'cerrada';
  entrada_en?: string | null;
  salida_en?: string | null;
  ticket_entrada?: string | null;
  ticket_salida?: string | null;
  alertas_salida?: AlertaSalida[] | null;
  bruto_kg: number;
  tara_kg: number | null;
  neto_kg: number | null;
  humedad_pct: number;
  impurezas_pct: number | null;
  danado_pct: number | null;
  humedad_base: number;
  impurezas_base: number;
  descuento_kg: number;
  descuento_humedad_pct?: number | null;
  descuento_impurezas_pct?: number | null;
  silo_id: string;
  lote_id: string | null;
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
export function estadoRecepcion(r: Pick<Recepcion, 'tipo' | 'anulada_en' | 'lote'> & { estado?: Recepcion['estado'] }): { texto: string; clase: 'gris' | 'verde' | 'oro' | 'rojo' } {
  if (r.anulada_en) return { texto: 'Anulada', clase: 'gris' };
  if (r.estado === 'en_planta') return { texto: 'En planta', clase: 'oro' };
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

// ---------------------------------------------------------------------------
// RC1 · Recepción en dos pesadas: tara habitual de la placa y alertas de la
// salida (las mismas reglas que tara_habitual_placa y alertas_salida_recepcion).
// ---------------------------------------------------------------------------
export const TOLERANCIA_TARA = 10;
export interface AlertaSalida { tipo: 'tara_habitual' | 'tara_baja' | 'neto_fuera' | 'silo_lleno'; texto: string }
export interface TaraHabitual { mediana: number; viajes: number }

const miles = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Mediana de una lista de taras (redondeada a 0,1 kg); null si está vacía. */
export function mediana(valores: number[]): number | null {
  if (!valores.length) return null;
  const o = [...valores].sort((a, b) => a - b);
  const m = o.length / 2;
  const v = o.length % 2 ? o[Math.floor(m)]! : (o[m - 1]! + o[m]!) / 2;
  return Math.round(v * 10) / 10;
}

/** Tara habitual por placa: mediana de sus últimas 10 taras cerradas (filas de la más nueva a la más vieja). */
export function tarasHabituales(filas: { placa: string; tara_kg: number | null; estado?: string | null; anulada_en?: string | null }[]): Record<string, TaraHabitual> {
  const por = new Map<string, number[]>();
  for (const f of filas) {
    if (f.anulada_en || f.tara_kg == null || (f.estado && f.estado !== 'cerrada')) continue;
    const placa = f.placa.trim().toUpperCase();
    const lista = por.get(placa) ?? [];
    if (lista.length < 10) lista.push(Number(f.tara_kg));
    por.set(placa, lista);
  }
  const out: Record<string, TaraHabitual> = {};
  for (const [placa, taras] of por) out[placa] = { mediana: mediana(taras)!, viajes: taras.length };
  return out;
}

/** Alertas antes de cerrar: tara lejos de la habitual, tara muy baja, neto raro para soya y silo que no alcanza. */
export function alertasSalida(d: {
  tipo: 'soya' | 'aditivo'; placa: string; bruto: number; tara: number; habitual: TaraHabitual | null; tolerancia: number;
  silo: { codigo: string; capacidadKg: number | null; saldoKg: number } | null;
}): AlertaSalida[] {
  const a: AlertaSalida[] = [];
  const tara = Math.round(d.tara * 10) / 10;
  const neto = d.bruto - tara;
  const h = d.habitual;
  if (h && h.viajes >= 2 && h.mediana > 0 && Math.abs(tara - h.mediana) > (h.mediana * d.tolerancia) / 100) {
    a.push({ tipo: 'tara_habitual', texto: `La tara (${miles(tara)} kg) se aleja más de ${d.tolerancia} % de la habitual de ${d.placa} (${miles(h.mediana)} kg en ${h.viajes} viajes).` });
  }
  if (d.tipo === 'soya' && tara < 3000) {
    a.push({ tipo: 'tara_baja', texto: `Una tara de ${tara.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg es muy baja para un camión. ¿Escribió el punto de miles?` });
  }
  if (d.tipo === 'soya' && (neto < 5000 || neto > 45000)) {
    a.push({ tipo: 'neto_fuera', texto: `El neto (${miles(neto)} kg) está fuera de lo normal para un camión de soya (5 a 45 t).` });
  }
  if (d.silo?.capacidadKg != null && d.silo.saldoKg + neto > d.silo.capacidadKg) {
    a.push({ tipo: 'silo_lleno', texto: `El neto no cabe en ${d.silo.codigo}: tiene ${miles(d.silo.saldoKg)} de ${miles(d.silo.capacidadKg)} kg y caben ${miles(Math.max(d.silo.capacidadKg - d.silo.saldoKg, 0))} kg.` });
  }
  return a;
}

/** «14,18» en una tara de soya: probablemente quiso decir 14.180 kg. Devuelve el valor sugerido o null. */
export function sugerenciaMiles(tara: number | null, bruto: number, soya: boolean): number | null {
  if (!soya || tara == null || !Number.isFinite(tara) || tara <= 0 || tara >= 3000) return null;
  const x = Math.round(tara * 1000 * 10) / 10;
  return x >= 3000 && x < bruto ? x : null;
}

/** Tiempo que lleva el camión en planta: «35 min», «2 h 05 min». */
export function espera(desdeIso: string, ahora = Date.now()): string {
  const min = Math.max(0, Math.floor((ahora - Date.parse(desdeIso)) / 60_000));
  if (min < 60) return `${min} min`;
  return `${Math.floor(min / 60)} h ${String(min % 60).padStart(2, '0')} min`;
}
