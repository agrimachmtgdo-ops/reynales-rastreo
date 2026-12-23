/**
 * Reportes de recepciones de planta (RR1–RR4): un solo cálculo para las pantallas, el Excel y el PDF.
 *
 * Reglas (plan aprobado 2026-12-05):
 *  - Recibida = recepción cerrada, no anulada (con neto y lote). Rechazada = estado «rechazada» (no entra a silo).
 *  - Neto físico = báscula; peso líquido = neto − descuento (neto × grado / 100 con la tabla de castigos).
 *  - Grado promedio = 100 × líquido / neto de lo recibido (ponderado por kg; vale también para las recepciones
 *    anteriores a la tabla de castigos, que solo tienen el descuento por humedad e impurezas). Lo que llega sin análisis
 *    no entra al promedio: se muestra «Sin análisis».
 *  - Rechazos y aceptados con condición: % de camiones cerrados (recibidos + rechazados).
 *  - Ranking de proveedores por peso líquido. Solo kg (sin Bs).
 */
import { esMateriaPrima, esPlataforma, gradoDeRecepcion, NOMBRE_RUBRO, placaTexto, RUBROS, type Recepcion, type Rubro } from './recepciones';

// ---------------------------------------------------------------------------
// Filtros comunes (en la URL)
// ---------------------------------------------------------------------------
export type Agrupar = 'dia' | 'semana' | 'mes';
export type DecisionFiltro = 'aceptada' | 'condicion' | 'rechazada';
export interface FiltrosRecepcion {
  desde: string;
  hasta: string;
  proveedores: string[];
  productos: string[];
  decision: DecisionFiltro | null;
  silo: string | null;
  zona: string | null;
  placa: string | null;
  guia: string | null;
  agrupar: Agrupar;
}

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const UUID = /^[0-9a-f-]{36}$/i;
type Parametros = Record<string, string | string[] | undefined>;

const lista = (v: string | string[] | undefined) => (Array.isArray(v) ? v : v ? [v] : []);
const texto = (v: string | string[] | undefined) => (typeof v === 'string' && v.trim() ? v.trim() : null);

export const sumarDias = (dia: string, n: number) => new Date(Date.parse(`${dia}T00:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);
export const diasEntre = (desde: string, hasta: string) => Math.round((Date.parse(`${hasta}T00:00:00Z`) - Date.parse(`${desde}T00:00:00Z`)) / 86_400_000) + 1;
/** Día de Bolivia (UTC−4) de una fecha con hora. */
export const diaBolivia = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);

/** Lunes de la semana del día (las semanas van de lunes a domingo). */
export function lunesDe(dia: string): string {
  const d = new Date(`${dia}T00:00:00Z`);
  return sumarDias(dia, -((d.getUTCDay() + 6) % 7));
}

/** Atajos de fechas de la barra de filtros. */
export function atajos(hoy: string): { id: string; texto: string; desde: string; hasta: string }[] {
  const mes = hoy.slice(0, 7);
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const inicioAnterior = new Date(Date.UTC(a, m - 2, 1)).toISOString().slice(0, 10);
  const finAnterior = sumarDias(`${mes}-01`, -1);
  return [
    { id: 'hoy', texto: 'Hoy', desde: hoy, hasta: hoy },
    { id: 'semana', texto: 'Esta semana', desde: lunesDe(hoy), hasta: hoy },
    { id: 'mes', texto: 'Este mes', desde: `${mes}-01`, hasta: hoy },
    { id: 'anterior', texto: 'Mes anterior', desde: inicioAnterior, hasta: finAnterior },
    { id: '30', texto: 'Últimos 30 días', desde: sumarDias(hoy, -29), hasta: hoy },
  ];
}

/** Lee los filtros de la URL. Por defecto: este mes hasta hoy, todo. Máximo 400 días. */
export function leerFiltros(p: Parametros, hoy: string): FiltrosRecepcion {
  let desde = typeof p.desde === 'string' && FECHA.test(p.desde) ? p.desde : `${hoy.slice(0, 7)}-01`;
  let hasta = typeof p.hasta === 'string' && FECHA.test(p.hasta) ? p.hasta : hoy;
  if (hasta > hoy) hasta = hoy;
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  if (diasEntre(desde, hasta) > 400) desde = sumarDias(hasta, -399);
  const decision = texto(p.decision);
  const agrupar = texto(p.agrupar);
  const dias = diasEntre(desde, hasta);
  return {
    desde, hasta,
    proveedores: lista(p.prov).filter((x) => UUID.test(x)),
    productos: lista(p.prod).filter((x) => UUID.test(x)),
    decision: decision === 'aceptada' || decision === 'condicion' || decision === 'rechazada' ? decision : null,
    silo: (() => { const s = texto(p.silo); return s && UUID.test(s) ? s : null; })(),
    zona: texto(p.zona)?.slice(0, 80) ?? null,
    placa: texto(p.placa)?.toUpperCase().slice(0, 15) ?? null,
    guia: texto(p.guia)?.slice(0, 30) ?? null,
    agrupar: agrupar === 'dia' || agrupar === 'semana' || agrupar === 'mes' ? agrupar : dias <= 31 ? 'dia' : dias <= 120 ? 'semana' : 'mes',
  };
}

/** Período anterior del mismo largo (para comparar). */
export function periodoAnterior(f: Pick<FiltrosRecepcion, 'desde' | 'hasta'>): { desde: string; hasta: string } {
  const n = diasEntre(f.desde, f.hasta);
  return { desde: sumarDias(f.desde, -n), hasta: sumarDias(f.desde, -1) };
}

/** Parámetros de la URL para los filtros (con cambios). Omite lo que está por defecto. */
export function consultaFiltros(f: FiltrosRecepcion, cambios: Partial<Record<keyof FiltrosRecepcion, string | string[] | null>> = {}): string {
  const q = new URLSearchParams();
  const v = { ...f, ...cambios } as Record<string, unknown>;
  q.set('desde', String(v.desde));
  q.set('hasta', String(v.hasta));
  for (const x of (v.proveedores as string[] | null) ?? []) q.append('prov', x);
  for (const x of (v.productos as string[] | null) ?? []) q.append('prod', x);
  for (const k of ['decision', 'silo', 'zona', 'placa', 'guia', 'agrupar'] as const) if (v[k]) q.set(k, String(v[k]));
  return q.toString();
}

/** ¿Hay filtros además de las fechas? */
export const hayFiltros = (f: FiltrosRecepcion) => !!(f.proveedores.length || f.productos.length || f.decision || f.silo || f.zona || f.placa || f.guia);

/** Filtros que la base no aplica (zona del proveedor y decisión «aceptada» por defecto). */
export function filtrarEnMemoria(filas: Recepcion[], f: FiltrosRecepcion): Recepcion[] {
  return filas.filter((r) => {
    if (f.zona && (r.proveedor?.zona ?? '').toLowerCase() !== f.zona.toLowerCase()) return false;
    if (f.decision) {
      const d = r.estado === 'rechazada' ? 'rechazada' : (r.decision ?? 'aceptada');
      if (d !== f.decision) return false;
    }
    return true;
  });
}

// ---------------------------------------------------------------------------
// Cálculo
// ---------------------------------------------------------------------------
const num = (v: unknown) => (v == null || v === '' ? 0 : Number(v) || 0);
export const recibida = (r: Recepcion) => !r.anulada_en && r.estado !== 'en_planta' && r.estado !== 'rechazada' && r.neto_kg != null;
export const rechazada = (r: Recepcion) => !r.anulada_en && r.estado === 'rechazada';
export const liquidoDe = (r: Recepcion) => Math.max(num(r.neto_kg) - num(r.descuento_kg), 0);

/** Kg descontados por rubro: el descuento se reparte según los puntos de castigo de cada rubro. */
export function kgPorRubro(r: Recepcion): { rubros: Partial<Record<Rubro, number>>; sinDetalle: number } {
  const desc = num(r.descuento_kg);
  const out: Partial<Record<Rubro, number>> = {};
  if (!(desc > 0)) return { rubros: out, sinDetalle: 0 };
  const c = r.castigos ?? null;
  const puntos = c ? RUBROS.reduce((s, k) => s + Math.max(num(c[k]), 0), 0) : 0;
  if (c && puntos > 0) {
    for (const k of RUBROS) { const x = Math.max(num(c[k]), 0); if (x > 0) out[k] = (desc * x) / puntos; }
    return { rubros: out, sinDetalle: 0 };
  }
  // Recepciones anteriores a la tabla de castigos: % de descuento por humedad e impurezas.
  const ph = num(r.descuento_humedad_pct);
  const pi = num(r.descuento_impurezas_pct);
  if (ph + pi > 0) {
    if (ph > 0) out.humedad = (desc * ph) / (ph + pi);
    if (pi > 0) out.impurezas = (desc * pi) / (ph + pi);
    return { rubros: out, sinDetalle: 0 };
  }
  return { rubros: out, sinDetalle: desc };
}

export interface Totales {
  camiones: number;
  recibidos: number;
  rechazados: number;
  condicion: number;
  enPlanta: number;
  anuladas: number;
  netoKg: number;
  liquidoKg: number;
  descuentoKg: number;
  /** 100 × líquido / neto de lo que tiene grado; null si nada lo tiene. */
  grado: number | null;
  /** 0 a 1 sobre camiones cerrados. */
  pctRechazos: number | null;
  pctCondicion: number | null;
  /** Humedad media ponderada por neto. */
  humedad: number | null;
  impurezas: number | null;
  conCastigo: number;
  rubros: Partial<Record<Rubro, number>>;
  sinDetalleKg: number;
}

export function totales(filas: Recepcion[]): Totales {
  const rec = filas.filter(recibida);
  const rech = filas.filter(rechazada);
  const neto = rec.reduce((s, r) => s + num(r.neto_kg), 0);
  const liquido = rec.reduce((s, r) => s + liquidoDe(r), 0);
  const ponderar = (campo: 'humedad_pct' | 'impurezas_pct') => {
    const con = rec.filter((r) => r[campo] != null);
    const base = con.reduce((s, r) => s + num(r.neto_kg), 0);
    return base > 0 ? con.reduce((s, r) => s + num(r[campo]) * num(r.neto_kg), 0) / base : null;
  };
  const rubros: Partial<Record<Rubro, number>> = {};
  let sinDetalle = 0;
  for (const r of rec) {
    const k = kgPorRubro(r);
    sinDetalle += k.sinDetalle;
    for (const [rubro, v] of Object.entries(k.rubros) as [Rubro, number][]) rubros[rubro] = (rubros[rubro] ?? 0) + v;
  }
  // El grado promedio es solo de lo que tiene grado: un aditivo sin análisis no cuenta como 100.
  const conGrado = rec.filter((r) => typeof gradoDeRecepcion(r) === 'number');
  const netoGrado = conGrado.reduce((s, r) => s + num(r.neto_kg), 0);
  const cerrados = rec.length + rech.length;
  const condicion = rec.filter((r) => r.decision === 'condicion').length;
  return {
    camiones: cerrados,
    recibidos: rec.length,
    rechazados: rech.length,
    condicion,
    enPlanta: filas.filter((r) => !r.anulada_en && r.estado === 'en_planta').length,
    anuladas: filas.filter((r) => !!r.anulada_en).length,
    netoKg: neto,
    liquidoKg: liquido,
    descuentoKg: neto - liquido,
    grado: netoGrado > 0 ? (100 * conGrado.reduce((s, r) => s + liquidoDe(r), 0)) / netoGrado : null,
    pctRechazos: cerrados ? rech.length / cerrados : null,
    pctCondicion: cerrados ? condicion / cerrados : null,
    humedad: ponderar('humedad_pct'),
    impurezas: ponderar('impurezas_pct'),
    conCastigo: rec.filter((r) => num(r.descuento_kg) > 0).length,
    rubros,
    sinDetalleKg: sinDetalle,
  };
}

/** Rubro que más kg descontó (o null). */
export function rubroPrincipal(t: Pick<Totales, 'rubros' | 'descuentoKg'>): { rubro: Rubro; nombre: string; kg: number; parte: number } | null {
  const orden = (Object.entries(t.rubros) as [Rubro, number][]).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
  const [rubro, kg] = orden[0] ?? [];
  if (!rubro || kg == null) return null;
  return { rubro, nombre: NOMBRE_RUBRO[rubro], kg, parte: t.descuentoKg > 0 ? kg / t.descuentoKg : 0 };
}

/** Serie por día, semana (lunes) o mes, con todos los períodos del rango (vacíos en 0). */
export function serie(filas: Recepcion[], f: Pick<FiltrosRecepcion, 'desde' | 'hasta' | 'agrupar'>): { clave: string; etiqueta: string; netoKg: number; liquidoKg: number; camiones: number }[] {
  const claveDe = (dia: string) => (f.agrupar === 'mes' ? dia.slice(0, 7) : f.agrupar === 'semana' ? lunesDe(dia) : dia);
  const claves: string[] = [];
  for (let d = f.desde; d <= f.hasta; d = sumarDias(d, 1)) { const k = claveDe(d); if (claves.at(-1) !== k) claves.push(k); }
  const mapa = new Map(claves.map((k) => [k, { netoKg: 0, liquidoKg: 0, camiones: 0 }]));
  for (const r of filas.filter(recibida)) {
    const x = mapa.get(claveDe(diaBolivia(r.fecha)));
    if (!x) continue;
    x.netoKg += num(r.neto_kg); x.liquidoKg += liquidoDe(r); x.camiones += 1;
  }
  const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  const dm = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
  return claves.map((k) => ({
    clave: k,
    etiqueta: f.agrupar === 'mes' ? `${meses[Number(k.slice(5, 7)) - 1]} ${k.slice(2, 4)}` : f.agrupar === 'semana' ? `Sem. ${dm(k)}` : dm(k),
    ...mapa.get(k)!,
  }));
}

export interface FilaGrupo extends Totales { id: string; nombre: string; codigo: string | null; zona: string | null }

/** Totales por producto o por proveedor, ordenados por peso líquido (mayor primero). */
export function porGrupo(filas: Recepcion[], por: 'producto' | 'proveedor'): FilaGrupo[] {
  const grupos = new Map<string, Recepcion[]>();
  for (const r of filas) {
    const id = por === 'producto' ? r.producto_id : r.proveedor_id;
    grupos.set(id, [...(grupos.get(id) ?? []), r]);
  }
  return [...grupos.entries()].map(([id, rs]) => {
    const r0 = rs[0]!;
    const nombre = por === 'producto' ? r0.producto?.nombre ?? '—' : r0.proveedor?.nombre ?? '—';
    const codigo = por === 'producto' ? (r0.producto as { codigo?: string } | null | undefined)?.codigo ?? null : r0.proveedor?.codigo ?? null;
    return { id, nombre, codigo, zona: por === 'proveedor' ? r0.proveedor?.zona ?? null : null, ...totales(rs) };
  }).filter((g) => g.camiones + g.enPlanta > 0)
    .sort((a, b) => b.liquidoKg - a.liquidoKg || b.camiones - a.camiones || a.nombre.localeCompare(b.nombre, 'es'));
}

/** Aditivos: recibidos, en cuarentena (lote sin liberar) y rechazados. */
export function resumenAditivos(filas: Recepcion[]): { recibidos: number; kg: number; cuarentena: number; cuarentenaKg: number; liberados: number; rechazados: number } {
  const ad = filas.filter((r) => r.tipo === 'aditivo' && !r.anulada_en && r.estado !== 'en_planta');
  const rech = ad.filter((r) => r.estado === 'rechazada' || r.lote?.estado === 'rechazado');
  const ok = ad.filter((r) => !rech.includes(r));
  const cuar = ok.filter((r) => r.lote?.estado !== 'liberado');
  return {
    recibidos: ok.length,
    kg: ok.reduce((s, r) => s + num(r.neto_kg), 0),
    cuarentena: cuar.length,
    cuarentenaKg: cuar.reduce((s, r) => s + num(r.neto_kg), 0),
    liberados: ok.length - cuar.length,
    rechazados: rech.length,
  };
}

/** Variación relativa (0,12 = +12 %); null si no hay base. */
export const variacionRel = (actual: number, anterior: number) => (anterior > 0 ? (actual - anterior) / anterior : null);

/** «Aceptado», «Con condición», «Rechazado», «En planta» o «Anulada». */
export function textoDecision(r: Recepcion): { texto: string; clase: 'verde' | 'oro' | 'rojo' | 'gris' } {
  if (r.anulada_en) return { texto: 'Anulada', clase: 'gris' };
  if (r.estado === 'en_planta') return { texto: 'En planta', clase: 'oro' };
  if (r.estado === 'rechazada' || r.decision === 'rechazada') return { texto: 'Rechazado', clase: 'rojo' };
  if (r.decision === 'condicion') return { texto: 'Con condición', clase: 'oro' };
  return { texto: 'Aceptado', clase: 'verde' };
}

/** «Período 01/12/2026 al 05/12/2026 · Proveedores: … · Productos: …» (impresión, PDF y Excel). */
export function textoFiltros(f: FiltrosRecepcion, o: { proveedores: { id: string; nombre: string }[]; productos: { id: string; nombre: string }[]; silos: { id: string; nombre: string }[] }): string {
  const nombres = (ids: string[], lista: { id: string; nombre: string }[]) => ids.map((id) => lista.find((x) => x.id === id)?.nombre ?? '—').join(', ');
  return [
    `Período ${textoPeriodo(f)}`,
    `Proveedores: ${f.proveedores.length ? nombres(f.proveedores, o.proveedores) : 'todos'}`,
    `Productos: ${f.productos.length ? nombres(f.productos, o.productos) : 'todos'}`,
    f.decision && `Decisión: ${f.decision === 'condicion' ? 'con condición' : f.decision === 'rechazada' ? 'rechazado' : 'aceptado'}`,
    f.silo && `Silo: ${o.silos.find((s) => s.id === f.silo)?.nombre ?? '—'}`,
    f.zona && `Zona: ${f.zona}`,
    f.placa && `Placa: ${f.placa}`,
    f.guia && `Guía: ${f.guia}`,
  ].filter(Boolean).join(' · ');
}

// ---------------------------------------------------------------------------
// Metas (RR1): configuracion → metas_recepcion()
// ---------------------------------------------------------------------------
export interface MetasRecepcion { grado: number; rechazos_pct: number; condicion_pct: number; planta_min: number }
export const METAS_RECEPCION_DEFECTO: MetasRecepcion = { grado: 97, rechazos_pct: 2, condicion_pct: 5, planta_min: 45 };

// ---------------------------------------------------------------------------
// Formatos
// ---------------------------------------------------------------------------
export const toneladas = (kg: number, dec = 1) => (kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });
export const kgEntero = (kg: number) => Math.round(kg).toLocaleString('es-BO');
export const pct1 = (x: number | null | undefined) => (x == null ? '—' : `${(x * 100).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`);
export const dec2 = (x: number | null | undefined) => (x == null ? '—' : x.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
export const dec1 = (x: number | null | undefined) => (x == null ? '—' : x.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 }));
export const fechaCorta = (dia: string) => `${dia.slice(8, 10)}/${dia.slice(5, 7)}/${dia.slice(0, 4)}`;
export const textoPeriodo = (f: Pick<FiltrosRecepcion, 'desde' | 'hasta'>) => (f.desde === f.hasta ? fechaCorta(f.desde) : `${fechaCorta(f.desde)} al ${fechaCorta(f.hasta)}`);

/** Base del ranking de proveedores: la soya; o los productos elegidos si se eligieron solo aditivos. */
export function baseProveedores(filas: Recepcion[], f: Pick<FiltrosRecepcion, 'productos'>, productos: { id: string; tipo: 'soya' | 'aditivo' }[]): Recepcion[] {
  const soloAditivos = f.productos.length > 0 && f.productos.every((id) => productos.find((x) => x.id === id)?.tipo === 'aditivo');
  return filas.filter((r) => (soloAditivos ? r.tipo === 'aditivo' : esMateriaPrima(r.tipo)));
}

// ---------------------------------------------------------------------------
// RR3 · Calidad y castigos
// ---------------------------------------------------------------------------
/** Recepción con quién decidió, anuló y pesó la salida (select de los reportes). */
export type RecepcionReporte = Recepcion & {
  autorizo?: { nombre: string } | null;
  anulo?: { nombre: string } | null;
  salio?: { nombre: string } | null;
};

/** Soya que llegó y se decidió (recibida o rechazada), sin anuladas ni camiones en planta. */
const decididas = (filas: Recepcion[]) => filas.filter((r) => !r.anulada_en && r.estado !== 'en_planta');

export const TRAMOS_HUMEDAD = [
  { id: 'base', texto: 'Hasta 13 %', hasta: 13 },
  { id: 't1', texto: '13,1 – 14 %', hasta: 14 },
  { id: 't2', texto: '14,1 – 16 %', hasta: 16 },
  { id: 't3', texto: '16,1 – 25 %', hasta: 25 },
  { id: 'sobre', texto: 'Sobre 25 %', hasta: Infinity },
] as const;

/** Camiones por tramo de humedad al llegar, y cuántos llegaron sobre la tolerancia (aviso «Sin secadora»). */
export function humedadPorTramo(filas: Recepcion[]): { tramos: { id: string; texto: string; camiones: number }[]; sinSecadora: number; total: number } {
  const rs = decididas(filas).filter((r) => r.humedad_pct != null);
  const tramos = TRAMOS_HUMEDAD.map((t) => ({ id: t.id, texto: t.texto, camiones: 0 }));
  for (const r of rs) {
    const h = Number(r.humedad_pct);
    const i = TRAMOS_HUMEDAD.findIndex((t) => h <= t.hasta + 1e-9);
    tramos[i < 0 ? tramos.length - 1 : i]!.camiones += 1;
  }
  return { tramos, sinSecadora: rs.filter((r) => Number(r.humedad_pct) > 13).length, total: rs.length };
}

const COLUMNA: Record<Rubro, keyof Recepcion> = {
  humedad: 'humedad_pct', impurezas: 'impurezas_pct', danado: 'danado_pct', inmaduro: 'inmaduro_pct', partido: 'partido_pct',
  calor: 'calor_pct', otros_colores: 'otros_colores_pct', enfermedades: 'enfermedades_pct',
};

/** «Dañado 27 %», «Insectos vivos», «Olor a moho»: lo que impidió aceptar sin condición. */
export function problemasTexto(r: Recepcion): { texto: string; grave: boolean }[] {
  const out: { texto: string; grave: boolean }[] = [];
  for (const p of r.problemas ?? []) {
    if (p.tipo === 'maximo' && p.rubro && (RUBROS as readonly string[]).includes(p.rubro)) {
      const rubro = p.rubro as Rubro;
      const v = r[COLUMNA[rubro]];
      out.push({ texto: `${NOMBRE_RUBRO[rubro]}${v == null ? '' : ` ${dec1(Number(v))} %`} sobre el máximo`, grave: false });
    } else if (p.tipo === 'insectos') out.push({ texto: 'Insectos vivos', grave: true });
    else if (p.tipo === 'olor') out.push({ texto: p.olor === 'moho' ? 'Olor a moho' : 'Olor anormal', grave: true });
  }
  if (!out.length && r.insectos_vivos) out.push({ texto: 'Insectos vivos', grave: true });
  if (!out.length && r.olor && r.olor !== 'normal') out.push({ texto: r.olor === 'moho' ? 'Olor a moho' : 'Olor anormal', grave: true });
  return out;
}

/** Camiones aceptados con condición o rechazados (los más nuevos primero). */
export function condicionesYRechazos(filas: RecepcionReporte[]) {
  const lista = decididas(filas).filter((r) => r.decision === 'condicion' || r.decision === 'rechazada' || r.estado === 'rechazada') as RecepcionReporte[];
  return {
    filas: [...lista].sort((a, b) => b.fecha.localeCompare(a.fecha)),
    condicion: lista.filter((r) => r.decision === 'condicion' && r.estado !== 'rechazada').length,
    rechazados: lista.filter((r) => r.estado === 'rechazada' || r.decision === 'rechazada').length,
    moho: decididas(filas).filter((r) => r.olor === 'moho').length,
    insectos: decididas(filas).filter((r) => r.insectos_vivos).length,
  };
}

// ---------------------------------------------------------------------------
// RR4 · Tiempos y control
// ---------------------------------------------------------------------------
export const ESPERA_LARGA_MIN = 120;

/**
 * Minutos entre la pesada de entrada y la de salida (null si falta una o está anulada). Una entrega en sacos
 * (báscula de plataforma) se registra y se cierra en un paso: no es un camión que espera, no cuenta (null).
 */
export function minutosEnPlanta(r: Recepcion): number | null {
  if (r.anulada_en || esPlataforma(r) || !r.entrada_en || !r.salida_en) return null;
  const m = (Date.parse(r.salida_en) - Date.parse(r.entrada_en)) / 60_000;
  return Number.isFinite(m) && m >= 0 ? m : null;
}

export const textoMinutos = (m: number | null | undefined) => {
  if (m == null) return '—';
  const t = Math.round(m);
  return t < 60 ? `${t} min` : `${Math.floor(t / 60)} h${t % 60 ? ` ${t % 60} min` : ''}`;
};

const ALERTAS_TARA = new Set(['tara_habitual', 'tara_baja']);
export const alertasTara = (r: Recepcion) => (r.anulada_en ? [] : (r.alertas_salida ?? []).filter((a) => ALERTAS_TARA.has(a.tipo)));

/** Cifras de tiempos y control del período. */
export function tiempos(filas: Recepcion[]) {
  const conTiempo = filas.map((r) => ({ r, m: minutosEnPlanta(r) })).filter((x): x is { r: Recepcion; m: number } => x.m != null);
  const orden = [...conTiempo].sort((a, b) => a.m - b.m);
  const n = orden.length;
  const mediana = n ? (n % 2 ? orden[(n - 1) / 2]!.m : (orden[n / 2 - 1]!.m + orden[n / 2]!.m) / 2) : null;
  const largas = conTiempo.filter((x) => x.m > ESPERA_LARGA_MIN);
  const peor = orden.at(-1) ?? null;
  return {
    medidos: n,
    mediana,
    largas: largas.length,
    peor: peor && peor.m > ESPERA_LARGA_MIN ? peor : null,
    alertas: filas.filter((r) => alertasTara(r).length > 0).length,
    anuladas: filas.filter((r) => !!r.anulada_en).length,
    enPlanta: filas.filter((r) => !r.anulada_en && r.estado === 'en_planta').length,
  };
}

/**
 * Camiones por hora de llegada (entrada en la báscula, hora de Bolivia), de la primera a la última hora con llegadas.
 * Las entregas en sacos (báscula de plataforma) no son camiones: no cuentan.
 */
export function porHoraLlegada(filas: Recepcion[]): { hora: number; camiones: number }[] {
  const cuenta = new Map<number, number>();
  for (const r of filas) {
    if (r.anulada_en || esPlataforma(r)) continue;
    const iso = r.entrada_en ?? r.fecha;
    const h = new Date(Date.parse(iso) - 4 * 3_600_000).getUTCHours();
    cuenta.set(h, (cuenta.get(h) ?? 0) + 1);
  }
  if (!cuenta.size) return [];
  const horas = [...cuenta.keys()];
  const out = [];
  for (let h = Math.min(...horas); h <= Math.max(...horas); h++) out.push({ hora: h, camiones: cuenta.get(h) ?? 0 });
  return out;
}

export interface EventoControl { fecha: string; tipo: 'anulada' | 'tara' | 'espera'; camion: string; detalle: string; responsable: string | null; id: string }

/** Registro de control: anulaciones, alertas de tara y esperas largas (lo más nuevo primero). */
export function registroControl(filas: RecepcionReporte[]): EventoControl[] {
  const out: EventoControl[] = [];
  for (const r of filas) {
    const camion = `${placaTexto(r.placa)} · ${r.proveedor?.nombre ?? '—'}`;
    if (r.anulada_en) out.push({ id: `${r.id}-a`, fecha: r.anulada_en, tipo: 'anulada', camion, detalle: r.motivo_anulacion ?? 'Sin motivo', responsable: r.anulo?.nombre ?? null });
    for (const a of alertasTara(r)) out.push({ id: `${r.id}-t-${a.tipo}`, fecha: r.salida_en ?? r.fecha, tipo: 'tara', camion, detalle: a.texto, responsable: r.salio?.nombre ?? null });
    const m = minutosEnPlanta(r);
    if (m != null && m > ESPERA_LARGA_MIN) out.push({ id: `${r.id}-e`, fecha: r.entrada_en ?? r.fecha, tipo: 'espera', camion, detalle: `${textoMinutos(m)} entre entrada y salida`, responsable: null });
  }
  return out.sort((a, b) => b.fecha.localeCompare(a.fecha));
}

export const NOMBRE_EVENTO: Record<EventoControl['tipo'], { texto: string; clase: 'rojo' | 'oro' | 'gris' }> = {
  anulada: { texto: 'Anulada', clase: 'rojo' }, tara: { texto: 'Alerta de tara', clase: 'oro' }, espera: { texto: 'Espera larga', clase: 'gris' },
};

/** Días entre dos fechas con hora (redondeado a 0,1). */
export const diasEntreFechas = (desde: string, hasta: string) => Math.max(0, Math.round(((Date.parse(hasta) - Date.parse(desde)) / 86_400_000) * 10) / 10);
