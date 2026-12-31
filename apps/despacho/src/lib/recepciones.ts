/** Recepción de soya en planta: cálculo del neto físico y del descuento comercial (mismo que en la base). */
import { placaNormal } from './boletaRecepcion.ts';

export const HUMEDAD_BASE = 13;

/** Peso bruto máximo en la báscula de recepción (igual que registrar_entrada_recepcion y el CHECK de la tabla). */
export const BRUTO_MAX_RECEPCION = 75000;

/**
 * Tipo de recepción (catálogo tipos_recepcion, Fase 0 · D). «soya» es el nombre que tenía la materia prima antes:
 * la base lo sigue aceptando y lo guarda como «materia_prima».
 */
export type TipoRecepcion = 'materia_prima' | 'aditivo' | 'otro' | 'soya';
export const esMateriaPrima = (tipo: string | null | undefined) => tipo === 'materia_prima' || tipo === 'soya';
export const NOMBRE_TIPO_RECEPCION: Record<'materia_prima' | 'aditivo' | 'otro', string> = {
  materia_prima: 'Materia prima', aditivo: 'Aditivo', otro: 'Otro material',
};

/** Límites de la báscula de camiones y del humedímetro por tipo (igual que registrar_entrada_recepcion). */
export const limitesRecepcion = (tipo: TipoRecepcion) =>
  (esMateriaPrima(tipo) ? { brutoMin: 1000, brutoMax: BRUTO_MAX_RECEPCION, humedadMin: 5 } : { brutoMin: 100, brutoMax: BRUTO_MAX_RECEPCION, humedadMin: 2 });
export const IMPUREZAS_BASE = 1;

export interface Recepcion {
  id: string;
  tipo: TipoRecepcion;
  /** Báscula: camión (dos pesadas) o plataforma (entregas chicas en sacos, una o varias pesadas). */
  pesaje?: 'camion' | 'plataforma' | null;
  sacos?: number | null;
  clase_id?: string | null;
  /** Rubros propios del producto que no tienen columna (por ejemplo, aflatoxina). */
  calidad?: Record<string, number> | null;
  fecha: string;
  proveedor_id: string;
  producto_id: string;
  guia: string | null;
  /** Vacía en una entrega en sacos (báscula de plataforma) sin vehículo: use placaTexto() para mostrarla. */
  placa: string | null;
  chofer: string | null;
  /** en_planta = pesó la entrada y espera la tara (sin neto ni lote); cerrada = con tara, neto y lote. */
  estado?: 'en_planta' | 'cerrada' | 'rechazada';
  entrada_en?: string | null;
  salida_en?: string | null;
  ticket_entrada?: string | null;
  ticket_salida?: string | null;
  /** Foto de la boleta («boletas/…») y si se pidió (recepciones con la hora real de la boleta). */
  foto_boleta?: string | null;
  pide_boleta?: boolean | null;
  alertas_salida?: AlertaSalida[] | null;
  bruto_kg: number;
  tara_kg: number | null;
  neto_kg: number | null;
  humedad_pct: number;
  impurezas_pct: number | null;
  danado_pct: number | null;
  inmaduro_pct?: number | null;
  partido_pct?: number | null;
  calor_pct?: number | null;
  otros_colores_pct?: number | null;
  enfermedades_pct?: number | null;
  olor?: 'normal' | 'moho' | 'otro' | null;
  insectos_vivos?: boolean | null;
  /** Grado de la tabla de castigos (100 − suma); null = sin tabla de castigos. */
  grado?: number | null;
  castigos?: Partial<Record<string, number>> | null;
  problemas?: { tipo: string; rubro?: string; olor?: string }[] | null;
  decision?: 'aceptada' | 'condicion' | 'rechazada' | null;
  /** Báscula dejó la muestra y la decisión para Calidad: sin ella el camión no descarga ni sale. */
  evalua_calidad?: boolean;
  decision_motivo?: string | null;
  decision_autoriza?: string | null;
  /** C2 · Cuándo y dónde se tomó la decisión: «entrada» (antes de descargar) o «salida» (camiones antiguos). */
  decision_en?: string | null;
  decision_momento?: 'entrada' | 'salida' | 'cambio' | null;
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
  /** analisis: los del lote (un aditivo no se libera sin uno). */
  lote?: { codigo: string; saldo_kg: number; estado: string; analisis?: { id: string }[] | null } | null;
}

/**
 * Grado que se muestra de una recepción: el de su tabla de castigos; «sin_analisis» en un aditivo sin análisis (antes
 * salía 100) o en una materia prima sin ningún rubro medido; null si no aplica (no entró, o el aditivo no lleva grado).
 * Las recepciones anteriores a la tabla de castigos usan su descuento.
 */
export function gradoDeRecepcion(r: Pick<Recepcion, 'tipo' | 'neto_kg' | 'descuento_kg' | 'grado' | 'anulada_en' | 'estado' | 'lote'>): number | 'sin_analisis' | null {
  const neto = Number(r.neto_kg ?? 0);
  if (r.anulada_en || r.estado === 'en_planta' || r.estado === 'rechazada' || !(neto > 0)) return null;
  if (r.grado != null) return Number(r.grado);
  const descuento = Number(r.descuento_kg ?? 0);
  if (!esMateriaPrima(r.tipo) && !(descuento > 0)) return r.lote?.analisis?.length ? null : 'sin_analisis';
  if (esMateriaPrima(r.tipo) && valoresVacios(r as unknown as Record<string, unknown>)) return 'sin_analisis';
  return (100 * Math.max(neto - descuento, 0)) / neto;
}
const valoresVacios = (r: Record<string, unknown>) => RUBROS.every((x) => r[COLUMNA_RUBRO[x]] == null)
  && Object.keys((r.calidad as Record<string, unknown> | null | undefined) ?? {}).length === 0;
export const textoGradoRecepcion = (g: number | 'sin_analisis' | null): string =>
  (g === 'sin_analisis' ? 'Sin análisis' : g == null ? '—' : textoGrado(Math.round(g * 100) / 100));

/** Estado visible de una recepción: anulada, o el estado del lote (aditivos en cuarentena, liberados o rechazados). */
export function estadoRecepcion(r: Pick<Recepcion, 'tipo' | 'anulada_en' | 'lote'> & { estado?: Recepcion['estado'] }): { texto: string; clase: 'gris' | 'verde' | 'oro' | 'rojo' } {
  if (r.anulada_en) return { texto: 'Anulada', clase: 'gris' };
  if (r.estado === 'en_planta') return { texto: 'En planta', clase: 'oro' };
  if (r.estado === 'rechazada') return { texto: 'Rechazado', clase: 'rojo' };
  if (r.tipo === 'aditivo') {
    if (r.lote?.estado === 'rechazado') return { texto: 'Rechazado', clase: 'rojo' };
    if (r.lote?.estado !== 'liberado') return { texto: 'Cuarentena', clase: 'oro' };
    return { texto: 'Liberado', clase: 'verde' };
  }
  return { texto: 'Disponible', clase: 'verde' };
}

/** La placa para mostrar: «Entrega en sacos» cuando la entrega de plataforma vino sin vehículo (nunca «null»). */
export const placaTexto = (placa: string | null | undefined) => (placa && placa.trim() ? placa : 'Entrega en sacos');
/** Una entrega en sacos (báscula de plataforma): no es un camión, no cuenta en esperas ni en la tara habitual. */
export const esPlataforma = (r: { pesaje?: string | null }) => r.pesaje === 'plataforma';

/**
 * Número de sacos escrito por el operador: «1.000» es mil (punto de miles, como en el total), «25» es 25.
 * Vacío → null; lo que no es un número entero → NaN (la pantalla y la base lo rechazan con su mensaje).
 */
export function leerSacos(texto: string | null | undefined): number | null {
  const t = (texto ?? '').trim().replace(/\s+/g, '');
  if (t === '') return null;
  const n = /^\d{1,3}(\.\d{3})+$/.test(t) ? Number(t.replace(/\./g, '')) : /^\d+$/.test(t) ? Number(t) : NaN;
  return Number.isInteger(n) ? n : NaN;
}

/** «Soya en grano industria · Proveedor» (el tipo de producto que llegó y quién lo trajo). */
export function origenRecepcion(r: Pick<Recepcion, 'tipo' | 'proveedor' | 'producto'>): string {
  return `${r.producto?.nombre ?? (r.tipo === 'aditivo' ? 'Aditivo' : 'Materia prima')} · ${r.proveedor?.nombre ?? '—'}`;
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
  return new Intl.DateTimeFormat('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })
    .format(new Date(iso)).replace(',', '');
}

/** Fecha y hora de La Paz para un campo datetime-local («2026-12-04T08:40»). */
export function ahoraLocal(ahora = new Date()): string {
  return new Date(ahora.getTime() - 4 * 3_600_000).toISOString().slice(0, 16);
}

/** Lo que escribe el usuario en datetime-local (hora de La Paz) → ISO con zona. */
export const isoDeLocal = (local: string) => `${local}:00-04:00`;

/** Select de la recepción con el proveedor del catálogo. */
export const SELECT_RECEPCION = '*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre, codigo), silo:silos(codigo, nombre), lote:lotes_producidos(codigo, saldo_kg, estado, analisis:analisis_lote(id))';

// ---------------------------------------------------------------------------
// RC1 · Recepción en dos pesadas: tara habitual de la placa y alertas de la
// salida (las mismas reglas que tara_habitual_placa y alertas_salida_recepcion).
// ---------------------------------------------------------------------------
export const TOLERANCIA_TARA = 10;
/** Rango normal del neto de un camión de materia prima mientras la base no tenga el suyo en configuracion. */
export const RANGO_NETO = { min: 5000, max: 45000 };
const toneladasTexto = (kilos: number) => (kilos / 1000).toLocaleString('es-BO', { maximumFractionDigits: 1 });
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

/** Tara habitual por placa (sin guion ni espacios: placaNormal): mediana de sus últimas 10 taras cerradas (de la más nueva a la más vieja). */
export function tarasHabituales(filas: { placa: string | null; tara_kg: number | null; estado?: string | null; anulada_en?: string | null; pesaje?: string | null }[]): Record<string, TaraHabitual> {
  const por = new Map<string, number[]>();
  for (const f of filas) {
    // Las entregas en báscula de plataforma no tienen tara de camión.
    if (!f.placa || (f.pesaje && f.pesaje !== 'camion') || f.anulada_en || f.tara_kg == null || (f.estado && f.estado !== 'cerrada')) continue;
    const placa = placaNormal(f.placa);
    const lista = por.get(placa) ?? [];
    if (lista.length < 10) lista.push(Number(f.tara_kg));
    por.set(placa, lista);
  }
  const out: Record<string, TaraHabitual> = {};
  for (const [placa, taras] of por) out[placa] = { mediana: mediana(taras)!, viajes: taras.length };
  return out;
}

/**
 * Alertas antes de cerrar: tara lejos de la habitual, tara muy baja, neto raro para un camión de materia prima y silo
 * que no alcanza. En la báscula de plataforma (sacos) solo cuenta el silo.
 */
export function alertasSalida(d: {
  tipo: TipoRecepcion; placa: string | null; bruto: number; tara: number; habitual: TaraHabitual | null; tolerancia: number;
  silo: { codigo: string; capacidadKg: number | null; saldoKg: number } | null; pesaje?: 'camion' | 'plataforma';
  /** Rango normal del neto (configuracion.recepcion_neto_min_kg y recepcion_neto_max_kg). */
  rangoNeto?: { min: number; max: number };
}): AlertaSalida[] {
  const rango = d.rangoNeto ?? RANGO_NETO;
  const a: AlertaSalida[] = [];
  const tara = Math.round(d.tara * 10) / 10;
  const neto = d.bruto - tara;
  const h = d.pesaje === 'plataforma' ? null : d.habitual;
  const camionMp = esMateriaPrima(d.tipo) && d.pesaje !== 'plataforma';
  if (h && h.viajes >= 2 && h.mediana > 0 && Math.abs(tara - h.mediana) > (h.mediana * d.tolerancia) / 100) {
    a.push({ tipo: 'tara_habitual', texto: `La tara (${miles(tara)} kg) se aleja más de ${d.tolerancia} % de la habitual de ${d.placa} (${miles(h.mediana)} kg en ${h.viajes} viajes).` });
  }
  if (camionMp && tara < 3000) {
    a.push({ tipo: 'tara_baja', texto: `Una tara de ${tara.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg es muy baja para un camión. ¿Escribió el punto de miles?` });
  }
  if (camionMp && (neto < rango.min || neto > rango.max)) {
    a.push({ tipo: 'neto_fuera', texto: `El neto (${miles(neto)} kg) está fuera de lo normal para un camión de materia prima (${toneladasTexto(rango.min)} a ${toneladasTexto(rango.max)} t).` });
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

// ---------------------------------------------------------------------------
// Castigos con la tabla local de Santa Cruz (mismo cálculo que castigo_rubro y
// grado_recepcion en la base): castigo = (valor − tolerancia) × relación, con
// los tramos sumados; grado = 100 − suma; peso líquido = neto × grado / 100.
// ---------------------------------------------------------------------------
export const RUBROS = ['humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'] as const;
export type Rubro = (typeof RUBROS)[number];
export const NOMBRE_RUBRO: Record<Rubro, string> = {
  humedad: 'Humedad', impurezas: 'Impurezas', danado: 'Dañado', inmaduro: 'Inmaduro', partido: 'Partido',
  calor: 'Dañado por calor', otros_colores: 'Otros colores', enfermedades: 'Enfermedades',
};
/** Columna de la recepción con el valor medido de cada rubro. */
export const COLUMNA_RUBRO: Record<Rubro, string> = {
  humedad: 'humedad_pct', impurezas: 'impurezas_pct', danado: 'danado_pct', inmaduro: 'inmaduro_pct', partido: 'partido_pct',
  calor: 'calor_pct', otros_colores: 'otros_colores_pct', enfermedades: 'enfermedades_pct',
};
export interface Tramo { desde: number; relacion: number }
export interface CastigoRubro { rubro: Rubro; tramos: Tramo[]; maximo: number | null; obligatorio: boolean }
export type Valores = Partial<Record<Rubro, number | null>>;

/** Tabla local de Santa Cruz (boletas de recepción de 2023): tolerancia, relación por punto y máximo. */
export const TABLA_SANTA_CRUZ: CastigoRubro[] = [
  { rubro: 'humedad', tramos: [{ desde: 13, relacion: 1 }], maximo: 25, obligatorio: true },
  { rubro: 'impurezas', tramos: [{ desde: 1, relacion: 1 }], maximo: 15, obligatorio: true },
  { rubro: 'danado', tramos: [{ desde: 8, relacion: 0.5 }], maximo: 25, obligatorio: false },
  { rubro: 'inmaduro', tramos: [{ desde: 3, relacion: 0.5 }, { desde: 5, relacion: 1 }], maximo: 10, obligatorio: false },
  { rubro: 'partido', tramos: [{ desde: 15, relacion: 0.25 }], maximo: 30, obligatorio: false },
  { rubro: 'calor', tramos: [{ desde: 0.5, relacion: 1 }], maximo: 5, obligatorio: false },
  { rubro: 'otros_colores', tramos: [{ desde: 2, relacion: 0.125 }], maximo: 10, obligatorio: false },
  { rubro: 'enfermedades', tramos: [{ desde: 2, relacion: 0.125 }], maximo: 10, obligatorio: false },
];

/** Filas de castigos_recepcion → lista en el orden de RUBROS. */
export function armarCastigos(filas: { rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[] | null | undefined): CastigoRubro[] {
  return RUBROS.flatMap((rubro) => {
    const f = (filas ?? []).find((x) => x.rubro === rubro);
    if (!f) return [];
    const tramos = (Array.isArray(f.tramos) ? f.tramos : []) as { desde: number; relacion: number }[];
    return [{ rubro, tramos: tramos.map((t) => ({ desde: Number(t.desde), relacion: Number(t.relacion) })).sort((a, b) => a.desde - b.desde),
      maximo: f.maximo == null ? null : Number(f.maximo), obligatorio: !!f.obligatorio }];
  });
}

const r2 = (n: number) => Math.round(n * 100) / 100;

/** Castigo de un rubro: suma de cada tramo sobre su «desde», hasta el siguiente. */
export function castigoRubro(tramos: Tramo[], valor: number | null | undefined): number {
  const v = valor ?? 0;
  const o = [...tramos].sort((a, b) => a.desde - b.desde);
  let total = 0;
  o.forEach((t, k) => {
    const hasta = o[k + 1]?.desde ?? v;
    total += Math.max(Math.min(v, hasta) - t.desde, 0) * t.relacion;
  });
  return r2(total);
}

export interface Grado { grado: number; castigos: Partial<Record<Rubro, number>>; sobreMaximo: Rubro[] }

/** Grado de una muestra; null si el producto no tiene tabla de castigos. */
export function gradoMuestra(tabla: CastigoRubro[], valores: Valores): Grado | null {
  if (!tabla.length) return null;
  const castigos: Partial<Record<Rubro, number>> = {};
  const sobreMaximo: Rubro[] = [];
  let suma = 0;
  for (const c of tabla) {
    const v = valores[c.rubro];
    const x = castigoRubro(c.tramos, v);
    castigos[c.rubro] = x;
    suma += x;
    if (c.maximo != null && v != null && v > c.maximo) sobreMaximo.push(c.rubro);
  }
  return { grado: Math.max(r2(100 - suma), 0), castigos, sobreMaximo };
}

/** Peso líquido a kg entero (como la boleta) y castigo en kg. */
export function pesoLiquido(neto: number, grado: number): { liquido: number; castigoKg: number } {
  const liquido = Math.round((neto * Math.max(grado, 0)) / 100);
  return { liquido, castigoKg: Math.max(neto - liquido, 0) };
}

const n2 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const nr = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 3 });
export const textoGrado = n2;

/** «0,5:1» para una relación por punto. */
export const textoRelacion = (r: number) => `${nr(r)}:1`;

/** Ayuda bajo el campo: «Castigo 2,20 (sobre 13,0)», «Sin castigo hasta 3,0» o «Sobre el máximo de 25,0». */
export function ayudaRubro(c: CastigoRubro | undefined, valor: number | null): { texto: string; clase: '' | 'oro' | 'rojo' } | null {
  if (!c || !c.tramos.length) return null;
  const tol = c.tramos[0]!.desde;
  const t1 = tol.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });
  if (c.maximo != null && valor != null && valor > c.maximo) {
    return { texto: `Sobre el máximo de ${c.maximo.toLocaleString('es-BO', { minimumFractionDigits: 1 })}: con condición o rechazo`, clase: 'rojo' };
  }
  const x = castigoRubro(c.tramos, valor);
  if (x > 0) return { texto: `Castigo ${n2(x)} (sobre ${t1}${c.tramos.length === 1 && c.tramos[0]!.relacion !== 1 ? ` · ${textoRelacion(c.tramos[0]!.relacion)}` : ''})`, clase: 'oro' };
  return { texto: `Sin castigo hasta ${t1}`, clase: '' };
}

/** Lo que impide «Aceptar» sin condición (igual que problemas_recepcion). */
export function problemasMuestra(g: Grado | null, insectos: boolean | null | undefined, olor: string | null | undefined): string[] {
  const out = (g?.sobreMaximo ?? []).map((r) => `${NOMBRE_RUBRO[r]} sobre su máximo`);
  if (insectos) out.push('insectos vivos');
  if (olor && olor !== 'normal') out.push(`olor ${olor === 'moho' ? 'a moho' : 'anormal'}`);
  return out;
}

/** Los mismos textos a partir de los problemas que guardó la base (columna problemas). */
export function textoProblemasGuardados(problemas: Recepcion['problemas']): string[] {
  return (problemas ?? []).map((p) => p.tipo === 'insectos' ? 'insectos vivos'
    : p.tipo === 'olor' ? `olor ${p.olor === 'moho' ? 'a moho' : 'anormal'}`
    : p.rubro && p.rubro in NOMBRE_RUBRO ? `${NOMBRE_RUBRO[p.rubro as keyof typeof NOMBRE_RUBRO]} sobre su máximo`
    : p.rubro ? `${p.rubro.replace(/_/g, ' ')} sobre su máximo` : 'muestra con problemas');
}

/**
 * Aviso de humedad alta: la planta no tiene secadora (decisión de Ronald, 2026-12-05).
 * Sobre la tolerancia de humedad (13 % en la tabla de Santa Cruz) y hasta su máximo: solo avisa,
 * no bloquea. Sobre el máximo ya lo cubre problemasMuestra (aceptar con condición o rechazar).
 */
export function avisoHumedad(castigos: CastigoRubro[], humedad: number | null | undefined): string | null {
  if (humedad == null || !Number.isFinite(humedad)) return null;
  const c = castigos.find((x) => x.rubro === 'humedad');
  const tolerancia = c?.tramos[0]?.desde ?? 13;
  if (humedad <= tolerancia) return null;
  if (c?.maximo != null && humedad > c.maximo) return null;
  return `Humedad sobre ${pct(tolerancia)} y la planta no tiene secadora: descargue en un silo aparte, vigile la temperatura y consúmalo primero. Solo es un aviso.`;
}

/** Valores medidos de una recepción guardada. */
export function valoresDe(r: Record<string, unknown>): Valores {
  const v: Valores = {};
  for (const rubro of RUBROS) {
    const x = r[COLUMNA_RUBRO[rubro]];
    v[rubro] = x == null || x === '' ? null : Number(x);
  }
  return v;
}

/** Resumen de un rubro para la lista: «13,0 → 1:1 · máx. 25,0». */
export function resumenRubro(c: CastigoRubro): string {
  const f = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });
  return `${c.tramos.map((t) => `${f(t.desde)} → ${textoRelacion(t.relacion)}`).join(', ')}${c.maximo != null ? ` · máx. ${f(c.maximo)}` : ''}`;
}

/** C2 · Quién puede autorizar o cambiar la decisión sobre un camión: la misma regla que la base (autoriza_recepcion). */
export const PERFILES_AUTORIZAN_RECEPCION = ['administrador', 'gerencia', 'produccion'] as const;
export function autorizaDecisionRecepcion(perfiles: readonly string[]): boolean {
  return perfiles.some((p) => (PERFILES_AUTORIZAN_RECEPCION as readonly string[]).includes(p));
}

/** Texto del rechazo en la ficha según cuándo se decidió (y si el grano ya estaba en el silo). */
export function textoRechazo(momento: 'entrada' | 'salida' | 'cambio' | null | undefined, conSilo: boolean): string {
  if (momento === 'entrada') return 'Rechazado en la entrada, sin descargar';
  if (momento === 'cambio') return conSilo ? 'Rechazado al cambiar la decisión, con el camión ya en el silo' : 'Rechazado al cambiar la decisión';
  return 'Rechazado en la salida';
}

/** C2 · Decisión sobre el camión (soya): se toma en la entrada, después de la muestra y antes de descargar. */
export type DecisionCamion = '' | 'aceptar' | 'condicion' | 'rechazar';
export const NOMBRE_DECISION: Record<'aceptada' | 'condicion' | 'rechazada', string> = {
  aceptada: 'Aceptado', condicion: 'Aceptado con condición', rechazada: 'Rechazado',
};

/**
 * Decisión que vale: «Aceptar» no se puede con problemas en la muestra (la regla de siempre), así que si la
 * muestra cambia y aparece un problema, la decisión vuelve a quedar sin elegir.
 */
export function decisionVigente(decision: DecisionCamion, problemas: string[]): DecisionCamion {
  return decision === 'aceptar' && problemas.length > 0 ? '' : decision;
}

/** Camión que espera la única evaluación, la de Calidad. */
export const esperaCalidad = (r: Pick<Recepcion, 'evalua_calidad' | 'decision' | 'estado'>) => !!r.evalua_calidad && !r.decision && r.estado === 'en_planta';

/** Lo que falta para autorizar la descarga (o para registrar el rechazo), en el orden de la pantalla. */
export function faltaParaDescargar(d: { decision: DecisionCamion; autoriza: string; motivo: string; silo: boolean; evaluaCalidad?: boolean }): string[] {
  if (d.evaluaCalidad) return d.silo ? [] : ['silo'];
  const out: string[] = [];
  if (d.decision === '') out.push('decisión');
  if (d.decision === 'condicion' || d.decision === 'rechazar') {
    if (!d.autoriza) out.push('quién autoriza');
    if (d.motivo.trim().length < 5) out.push('motivo');
  }
  if (d.decision !== 'rechazar' && !d.silo) out.push('silo');
  return out;
}

// ---------------------------------------------------------------------------
// Fase 0 · D · Recepción configurable por producto: rubros de la muestra, clases o calibres y báscula de
// plataforma (mismas reglas que rubros_de_recepcion, muestra_recepcion y registrar_entrada_recepcion).
// ---------------------------------------------------------------------------
export interface RubroRecepcion {
  rubro: string; nombre: string; unidad: string; minimo: number; maximo: number; obligatorio: boolean; tope_alerta: number | null; orden: number;
  /** Máximo para aceptar: sobre él solo «Aceptar con condición» o «Rechazar» (la base lo exige). Vacío = solo el tope avisa. */
  maximo_aceptar?: number | null;
}
export interface ClaseProducto { id: string; codigo: string; nombre: string | null; regla: string | null }

/** Los rubros que tenían su propia columna (se guardan en *_pct); los demás van en «calidad». */
export const esRubroFijo = (rubro: string): rubro is Rubro => (RUBROS as readonly string[]).includes(rubro);

/** Rubros de siempre por tipo (los que usa un producto sin lista propia): igual que rubros_por_omision. */
export function rubrosPorOmision(tipo: TipoRecepcion, humedadTope: number | null = null, impurezasTope: number | null = null): RubroRecepcion[] {
  if (!esMateriaPrima(tipo)) {
    return [
      { rubro: 'humedad', nombre: 'Humedad', unidad: '%', minimo: 2, maximo: 30, obligatorio: true, tope_alerta: humedadTope, orden: 1 },
      { rubro: 'impurezas', nombre: 'Impurezas', unidad: '%', minimo: 0, maximo: 20, obligatorio: false, tope_alerta: impurezasTope, orden: 2 },
    ];
  }
  return RUBROS.map((rubro, k) => ({
    rubro, nombre: NOMBRE_RUBRO[rubro], unidad: '%',
    minimo: rubro === 'humedad' ? 5 : 0, maximo: rubro === 'humedad' ? 30 : rubro === 'impurezas' ? 20 : 100,
    obligatorio: rubro === 'humedad' || rubro === 'impurezas',
    tope_alerta: rubro === 'humedad' ? humedadTope : rubro === 'impurezas' ? impurezasTope : null, orden: k + 1,
  }));
}

/** Filas de rubros_de_recepcion de un producto → lista ordenada (o los de siempre si no vino ninguna). */
export function armarRubros(filas: Partial<RubroRecepcion>[] | null | undefined, tipo: TipoRecepcion,
  humedadTope: number | null = null, impurezasTope: number | null = null): RubroRecepcion[] {
  const lista = (filas ?? []).filter((f) => f.rubro).map((f, k) => ({
    rubro: String(f.rubro), nombre: String(f.nombre ?? f.rubro), unidad: String(f.unidad ?? '%'),
    minimo: Number(f.minimo ?? 0), maximo: Number(f.maximo ?? 100), obligatorio: !!f.obligatorio,
    tope_alerta: f.tope_alerta == null ? null : Number(f.tope_alerta), orden: Number(f.orden ?? k + 1),
    maximo_aceptar: f.maximo_aceptar == null ? null : Number(f.maximo_aceptar),
  }));
  return lista.length ? lista.sort((a, b) => a.orden - b.orden || a.rubro.localeCompare(b.rubro)) : rubrosPorOmision(tipo, humedadTope, impurezasTope);
}

const nb = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 3 });

/**
 * Error de un valor de la muestra según su rubro (null si está bien). Mismos textos que la pantalla de siempre:
 * «La humedad va de 5 a 30 %.», «Las impurezas van de 0 a 20 %.», «Dañado va de 0 a 100 %.».
 */
export function errorRubro(r: RubroRecepcion, valor: number | null): string | null {
  const rango = r.rubro === 'humedad' ? `La humedad va de ${nb(r.minimo)} a ${nb(r.maximo)} %.`
    : r.rubro === 'impurezas' ? `Las impurezas van de ${nb(r.minimo)} a ${nb(r.maximo)} %.`
    : `${r.nombre} va de ${nb(r.minimo)} a ${nb(r.maximo)} ${r.unidad}.`;
  if (valor == null) return r.obligatorio ? (r.rubro === 'humedad' || r.rubro === 'impurezas' ? rango : `Escriba ${r.nombre.toLowerCase()} de la muestra.`) : null;
  // Como la base: humedad e impurezas se redondean a un decimal antes de revisar (30,04 % vale como 30,0 %);
  // los demás rubros se revisan con lo escrito (100,04 no vale).
  const v = r.rubro === 'humedad' || r.rubro === 'impurezas' ? Math.round(valor * 10) / 10 : valor;
  if (!Number.isFinite(v) || v < r.minimo || v > r.maximo) return rango;
  return null;
}

/** «Aflatoxina sobre su máximo»: sobre el máximo para aceptar del rubro solo vale con condición o rechazo (como la base). */
export function sobreMaximoAceptar(r: RubroRecepcion, valor: number | null): string | null {
  if (r.maximo_aceptar == null || valor == null || !(valor > r.maximo_aceptar)) return null;
  return `${r.nombre} sobre su máximo`;
}

/** Problemas de los rubros propios (sin columna) y de los máximos para aceptar, sin repetir los de la tabla de castigos. */
export function problemasRubros(rubros: RubroRecepcion[], valor: (rubro: string) => number | null,
  propios: CastigoPropio[], yaSobreMaximo: readonly string[]): string[] {
  const out: string[] = [];
  const vistos = new Set<string>(yaSobreMaximo);
  for (const c of propios) {
    const v = valor(c.rubro);
    if (c.maximo != null && v != null && v > c.maximo && !vistos.has(c.rubro)) { out.push(`${c.nombre} sobre su máximo`); vistos.add(c.rubro); }
  }
  for (const r of rubros) {
    if (!vistos.has(r.rubro) && sobreMaximoAceptar(r, valor(r.rubro))) { out.push(`${r.nombre} sobre su máximo`); vistos.add(r.rubro); }
  }
  return out;
}

/**
 * Castigo de un rubro propio del producto (por ejemplo, aflatoxina en ppb): la tabla de castigos de la base admite
 * los rubros de la muestra del producto, con su unidad y su rango.
 */
export interface CastigoPropio { rubro: string; nombre: string; unidad: string; tramos: Tramo[]; maximo: number | null; obligatorio: boolean }

/** Filas de castigos_recepcion → los castigos de rubros propios (los que no son de los 8 de siempre), con su nombre. */
export function armarCastigosPropios(filas: { rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[] | null | undefined,
  rubros: RubroRecepcion[]): CastigoPropio[] {
  return (filas ?? []).filter((f) => !esRubroFijo(f.rubro)).map((f) => {
    const rb = rubros.find((r) => r.rubro === f.rubro);
    const tramos = (Array.isArray(f.tramos) ? f.tramos : []) as { desde: number; relacion: number }[];
    return { rubro: f.rubro, nombre: rb?.nombre ?? f.rubro.replace(/_/g, ' '), unidad: rb?.unidad ?? '',
      tramos: tramos.map((t) => ({ desde: Number(t.desde), relacion: Number(t.relacion) })).sort((a, b) => a.desde - b.desde),
      maximo: f.maximo == null ? null : Number(f.maximo), obligatorio: !!f.obligatorio };
  }).sort((a, b) => (rubros.findIndex((r) => r.rubro === a.rubro) - rubros.findIndex((r) => r.rubro === b.rubro)) || a.rubro.localeCompare(b.rubro));
}

/** «Aflatoxina sobre su tope de 20 ppb»: solo aviso en pantalla (como el tope de humedad), no impide aceptar. */
export function sobreTope(r: RubroRecepcion, valor: number | null): string | null {
  if (r.tope_alerta == null || valor == null || !(valor > r.tope_alerta)) return null;
  return `${r.nombre} sobre el tope de ${nb(r.tope_alerta)}${r.unidad === '%' ? ' %' : ` ${r.unidad}`}`;
}

/** Una pesada de la báscula de plataforma: peso, tara (envase o tarima, opcional) y sacos (opcional). */
export interface Pesada { bruto: number | null; tara: number | null; sacos: number | null }

/** Suma de las pesadas (bruto, tara y neto a 0,1 kg; sacos si se contaron) y el primer error, si hay. */
export function totalPesadas(pesadas: Pesada[]): { bruto: number; tara: number; neto: number; sacos: number | null; error: string | null } {
  let bruto = 0;
  let tara = 0;
  let sacos: number | null = null;
  let error: string | null = null;
  pesadas.forEach((p, k) => {
    const b = p.bruto == null ? null : Math.round(p.bruto * 10) / 10;
    const t = p.tara == null ? 0 : Math.round(p.tara * 10) / 10;
    if (!error && (b == null || !Number.isFinite(b) || b <= 0 || b > BRUTO_MAX_RECEPCION)) error = `Pesada ${k + 1}: escriba el peso (mayor que 0 y hasta 75.000 kg).`;
    else if (!error && (!Number.isFinite(t) || t < 0 || t >= (b ?? 0))) error = `Pesada ${k + 1}: la tara (envase o tarima) no puede ser negativa ni igual o mayor que el peso.`;
    else if (!error && p.sacos != null && !Number.isInteger(p.sacos)) error = `Pesada ${k + 1}: los sacos se cuentan enteros (sin decimales), de 1 a 10.000.`;
    else if (!error && p.sacos != null && (p.sacos < 1 || p.sacos > 10000)) error = `Pesada ${k + 1}: los sacos van de 1 a 10.000.`;
    bruto += b != null && Number.isFinite(b) ? b : 0;
    tara += Number.isFinite(t) ? t : 0;
    if (p.sacos != null && Number.isFinite(p.sacos)) sacos = (sacos ?? 0) + p.sacos;
  });
  if (!pesadas.length) error = 'Escriba al menos una pesada de la báscula de plataforma.';
  else if (!error && bruto > BRUTO_MAX_RECEPCION) error = 'La suma de las pesadas pasa de 75.000 kg: registre otra recepción.';
  const r1 = (n: number) => Math.round(n * 10) / 10;
  return { bruto: r1(bruto), tara: r1(tara), neto: r1(bruto - tara), sacos, error };
}
