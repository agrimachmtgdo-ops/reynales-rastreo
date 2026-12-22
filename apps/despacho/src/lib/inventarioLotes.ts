/**
 * L3 · Inventario de lotes renovado: agrupar por producto con subtotal, origen del lote, último movimiento,
 * ajustes de la semana y búsqueda. Funciones puras, sin base de datos (se prueban en pruebas/inventarioLotes.test.ts).
 */

/** Lo mínimo de un lote para agrupar y sumar. */
export interface LoteInventario {
  id: string;
  producto_id: string;
  codigo: string;
  presentacion: string;
  saldo_unidades: number | null;
  saldo_kg: number;
  producto: { nombre: string } | null;
}

export interface GrupoProducto<T extends LoteInventario> {
  producto_id: string;
  nombre: string;
  lotes: T[];
  /** Sacos o big bags con saldo (null si todo el grupo es a granel). */
  unidades: number | null;
  /** Nombre de la unidad para el subtotal: «sacos», «big bags» o «unidades» si se mezclan. */
  unidad: string | null;
  kg: number;
}

const UNIDAD: Record<string, string> = { saco_50: 'sacos', saco_40: 'sacos', big_bag_1200: 'big bags' };

/** Agrupa por producto respetando el orden recibido (FEFO): el grupo aparece donde está su primer lote. */
export function agruparPorProducto<T extends LoteInventario>(lotes: T[]): GrupoProducto<T>[] {
  const grupos = new Map<string, GrupoProducto<T>>();
  for (const l of lotes) {
    let g = grupos.get(l.producto_id);
    if (!g) {
      g = { producto_id: l.producto_id, nombre: l.producto?.nombre ?? 'Producto', lotes: [], unidades: null, unidad: null, kg: 0 };
      grupos.set(l.producto_id, g);
    }
    g.lotes.push(l);
    g.kg += Number(l.saldo_kg) || 0;
    if (l.presentacion !== 'granel' && l.saldo_unidades != null) {
      g.unidades = (g.unidades ?? 0) + Number(l.saldo_unidades);
      const u = UNIDAD[l.presentacion] ?? 'unidades';
      g.unidad = g.unidad == null || g.unidad === u ? u : 'unidades';
    }
  }
  return [...grupos.values()];
}

/** «Subtotal 2 lotes · 286 sacos · 14.300 kg». */
export function textoSubtotal(g: GrupoProducto<LoteInventario>): string {
  const partes = [`${g.lotes.length} ${g.lotes.length === 1 ? 'lote' : 'lotes'}`];
  if (g.unidades != null) partes.push(`${g.unidades.toLocaleString('es-BO')} ${g.unidad}`);
  partes.push(`${Math.round(g.kg).toLocaleString('es-BO')} kg`);
  return `Subtotal ${partes.join(' · ')}`;
}

/** Turno que envasó el lote (si vino de un turno de planta). */
export interface TurnoOrigen { fecha: string; turno: { nombre: string } | null; linea: { nombre: string } | null }

/** «Inventario inicial», «Turno Tarde 05/12 · Línea 1» o «Registro manual». */
export function textoOrigen(origen: string, turno: TurnoOrigen | null): string {
  if (origen === 'inventario_inicial') return 'Inventario inicial';
  if (turno) {
    const dia = `${turno.fecha.slice(8, 10)}/${turno.fecha.slice(5, 7)}/${turno.fecha.slice(0, 4)}`;
    return `Turno ${turno.turno?.nombre ?? ''} ${dia}${turno.linea?.nombre ? ` · ${turno.linea.nombre}` : ''}`.replace(/\s+/g, ' ');
  }
  return 'Registro manual';
}

/** «hace 5 min», «hace 3 h», «hace 1 día», «hace 12 días». */
export function haceTexto(iso: string, ahora: number = Date.now()): string {
  const min = Math.max(0, Math.round((ahora - Date.parse(iso)) / 60_000));
  if (min < 60) return min <= 1 ? 'hace un momento' : `hace ${min} min`;
  const h = Math.round(min / 60);
  if (h < 24) return `hace ${h} h`;
  const d = Math.round(h / 24);
  return `hace ${d} ${d === 1 ? 'día' : 'días'}`;
}

/** Movimiento del lote tal como llega para la columna «Último movimiento». */
export interface MovimientoInventario {
  lote_id: string;
  tipo: string;
  motivo_tipo: string | null;
  unidades: number | null;
  kg: number;
  creado_en: string;
  asignacion: { mision: { codigo: string } | null } | null;
  /** Obs. 53 · código del lote de sacos al que se envasó este granel (si el movimiento es de un envasado desde silo). */
  envasadoA?: string | null;
}

const CORTO: Record<string, string> = { ajuste: 'Ajuste', correccion: 'Corrección', carga: 'Carga', devolucion: 'Devolución', produccion: 'Envasado', inventario_inicial: 'Inventario inicial' };

/** «Carga −406 sacos · MSN-BQG7YYYN» o «Ajuste conteo −251 sacos». */
export function textoMovimiento(
  m: MovimientoInventario, presentacion: string,
  /** TIPOS_MOVIMIENTO y MOTIVOS_AJUSTE de lotesProducidos (se pasan para que esta función no dependa de otros módulos). */
  tipos: Record<string, string> = {}, motivos: { id: string; nombre: string }[] = [],
): string {
  const signo = Number(m.kg) >= 0 ? '+' : '−';
  const unidad = presentacion === 'granel' || m.unidades == null
    ? `${Math.abs(Number(m.kg)).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`
    : `${Math.abs(Number(m.unidades)).toLocaleString('es-BO')} ${UNIDAD[presentacion] ?? 'unidades'}`;
  let nombre = CORTO[m.tipo] ?? tipos[m.tipo] ?? m.tipo;
  if ((m.tipo === 'ajuste' || m.tipo === 'correccion') && m.motivo_tipo) {
    nombre += ` ${(motivos.find((x) => x.id === m.motivo_tipo)?.nombre ?? m.motivo_tipo).toLowerCase()}`;
  }
  const mision = m.asignacion?.mision?.codigo;
  // Obs. 53: la salida del granel por un envasado desde silo no es un «consumo en planta».
  if (m.envasadoA && Number(m.kg) < 0) return `Envasado a sacos → ${m.envasadoA} ${signo}${unidad}`;
  return `${nombre} ${signo}${unidad}${mision ? ` · ${mision}` : ''}`;
}

/** Carga neta de una misión en el lote: lo cargado menos lo bajado del camión (devoluciones). */
export interface CargaNeta { mision: string; kg: number; unidades: number | null; devoluciones: number }

export interface ResumenMovLote { ultimo: MovimientoInventario; ajustesSemana: number; neta: CargaNeta | null }

/**
 * Último movimiento de cada lote y cuántos ajustes o correcciones tuvo en los últimos 7 días.
 * Si lo último fue una carga o una devolución de una misión que tuvo devoluciones, «neta» trae la carga neta
 * de esa misión en el lote, para mostrar lo que de verdad se fue en vez de cada corrección suelta.
 */
export function resumenMovimientos(movs: MovimientoInventario[], ahora: number = Date.now()): Map<string, ResumenMovLote> {
  const desde = ahora - 7 * 86_400_000;
  const r = new Map<string, ResumenMovLote>();
  const porLote = new Map<string, MovimientoInventario[]>();
  for (const m of movs) {
    const actual = r.get(m.lote_id);
    if (!actual) r.set(m.lote_id, { ultimo: m, ajustesSemana: 0, neta: null });
    else if (Date.parse(m.creado_en) > Date.parse(actual.ultimo.creado_en)) actual.ultimo = m;
    if ((m.tipo === 'ajuste' || m.tipo === 'correccion') && Date.parse(m.creado_en) >= desde) r.get(m.lote_id)!.ajustesSemana += 1;
    if (!porLote.has(m.lote_id)) porLote.set(m.lote_id, []);
    porLote.get(m.lote_id)!.push(m);
  }
  for (const [lote, x] of r) {
    const mision = x.ultimo.asignacion?.mision?.codigo;
    if (!mision || (x.ultimo.tipo !== 'carga' && x.ultimo.tipo !== 'devolucion')) continue;
    const deMision = porLote.get(lote)!.filter((m) => (m.tipo === 'carga' || m.tipo === 'devolucion') && m.asignacion?.mision?.codigo === mision);
    const devoluciones = deMision.filter((m) => m.tipo === 'devolucion').length;
    if (devoluciones === 0) continue;
    const kg = deMision.reduce((t, m) => t + Number(m.kg), 0);
    const unidades = deMision.some((m) => m.unidades == null) ? null : deMision.reduce((t, m) => t + Number(m.unidades), 0);
    x.neta = { mision, kg: Math.round(kg * 10) / 10, unidades, devoluciones };
  }
  return r;
}

/** «Carga neta −172 sacos · MSN-UXWU3R6E» o «Carga anulada (bajada del camión) · MSN-UXWU3R6E». */
export function textoCargaNeta(n: CargaNeta, presentacion: string): string {
  if (Math.abs(n.kg) < 0.05) return `Carga anulada (bajada del camión) · ${n.mision}`;
  const cantidad = presentacion === 'granel' || n.unidades == null
    ? `${Math.abs(n.kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`
    : `${Math.abs(n.unidades).toLocaleString('es-BO')} ${UNIDAD[presentacion] ?? 'unidades'}`;
  return `Carga neta ${n.kg < 0 ? '−' : '+'}${cantidad} · ${n.mision}`;
}

/** Texto de búsqueda normalizado como lo guarda la base (mayúsculas, sin espacios ni signos raros). */
export const normalizarBusqueda = (q: string) => q.toUpperCase().replace(/[^A-Z0-9./-]/g, '');

/** Un lote coincide si su número contiene lo buscado o si salió en las cargas encontradas (cliente o placa). */
export function coincideLote(codigo: string, q: string, codigosEncontrados: Set<string>): boolean {
  const n = normalizarBusqueda(q);
  if (!n) return true;
  return codigo.toUpperCase().includes(n) || codigosEncontrados.has(codigo.toUpperCase());
}

/** Una carga de la búsqueda «¿A dónde fue?» (lo que devuelve buscar_lote). */
export interface CargaDestino {
  lote: string;
  producto: string;
  presentacion: string;
  unidades: number | null;
  kg: number;
  etapa: string;
  entrega: string | null;
}

export interface GrupoDestino<T extends CargaDestino> { producto: string; cargas: T[]; unidades: number | null; unidad: string | null; kg: number }

/** Agrupa las cargas por producto (calibre), en el orden en que llegan. */
export function agruparDestinos<T extends CargaDestino>(cargas: T[]): GrupoDestino<T>[] {
  const grupos = new Map<string, GrupoDestino<T>>();
  for (const c of cargas) {
    let g = grupos.get(c.producto);
    if (!g) { g = { producto: c.producto, cargas: [], unidades: null, unidad: null, kg: 0 }; grupos.set(c.producto, g); }
    g.cargas.push(c);
    g.kg += Number(c.kg) || 0;
    if (c.presentacion !== 'granel' && c.unidades != null) {
      g.unidades = (g.unidades ?? 0) + Number(c.unidades);
      const u = UNIDAD[c.presentacion] ?? 'unidades';
      g.unidad = g.unidad == null || g.unidad === u ? u : 'unidades';
    }
  }
  return [...grupos.values()];
}

/** Calibre corto a partir del nombre («Soya en grano C-2» → «C-2»); null si no tiene. */
export const calibreDe = (nombre: string | null | undefined) => nombre?.match(/\bC-\d\b/)?.[0] ?? null;

/* ── Obs. 52 a 60 del registro guiado del 13/12/2026: origen del envasado, estado del granel, atraso y tabla compacta. ── */

/** Una parte de un envasado desde silo: de qué lote de silo salió y a qué lote de sacos fue (envasados_silo.detalle.partes). */
export interface ParteEnvasado { envasado_id: string; silo: string; origen_id: string | null; origen: string | null; lote_id: string; codigo: string; kg: number }

/** Origen de cada lote de sacos y destino de cada salida de granel, a partir de las partes de los envasados. */
export function mapasEnvasado(partes: ParteEnvasado[]): {
  origenDe: Map<string, { silo: string; origenes: { id: string | null; codigo: string }[] }>;
  destinoDe: Map<string, string>;
} {
  const origenDe = new Map<string, { silo: string; origenes: { id: string | null; codigo: string }[] }>();
  const destinoDe = new Map<string, string>();
  for (const p of partes) {
    const o = origenDe.get(p.lote_id) ?? { silo: p.silo, origenes: [] };
    if (p.origen && !o.origenes.some((x) => x.codigo === p.origen)) o.origenes.push({ id: p.origen_id, codigo: p.origen });
    origenDe.set(p.lote_id, o);
    if (p.origen_id) destinoDe.set(`${p.envasado_id}|${p.origen_id}`, p.codigo);
  }
  return { origenDe, destinoDe };
}

/** «Envasado de EX-01 ← HIS-261213-01» (o con varios lotes de silo separados por coma). */
export function textoOrigenEnvasado(o: { silo: string; origenes: { codigo: string }[] }): string {
  return `Envasado de ${o.silo}${o.origenes.length ? ` ← ${o.origenes.map((x) => x.codigo).join(', ')}` : ''}`;
}

/** Días enteros de «desde» a «hasta» (fechas aaaa-mm-dd). */
const diasEntreIso = (desde: string, hasta: string) =>
  Math.round((Date.parse(`${hasta.slice(0, 10)}T12:00:00Z`) - Date.parse(`${desde.slice(0, 10)}T12:00:00Z`)) / 86_400_000);

/**
 * Obs. 56 · días de atraso de un lote en análisis: la liberación se espera a los «dias_liberacion» del producto
 * (Catálogos › Productos); con 0 o sin dato, al día siguiente de producido. 0 = no está atrasado.
 */
export function diasAtraso(l: { estado: string; fecha_produccion: string }, hoy: string, diasLiberacion: number | null | undefined): number {
  if (l.estado !== 'en_analisis') return 0;
  const plazo = Math.max(1, Number(diasLiberacion) || 0);
  return Math.max(0, diasEntreIso(l.fecha_produccion, hoy) - plazo);
}

/** Obs. 55 · ¿el lote es harina a granel que espera en su silo (no en un turno abierto)? */
export function enSilo(l: { presentacion: string; silo_id?: string | null; estado: string; turno?: { estado?: string | null } | null }): boolean {
  return l.presentacion === 'granel' && Boolean(l.silo_id) && (l.estado === 'en_produccion' || l.estado === 'en_analisis')
    && (l.turno?.estado ?? 'cerrado') !== 'abierto';
}

/** Estado que muestra la tabla: «En silo» (gris), «Atrasado 2 d» (rojo) o el estado del lote. */
export function estadoMostrado(
  l: { presentacion: string; silo_id?: string | null; estado: string; fecha_produccion: string; turno?: { estado?: string | null } | null },
  hoy: string, diasLiberacion: number | null | undefined, nombre: (e: string) => string,
): { texto: string; tono: 'gris' | 'rojo' | 'ambar' | 'verde'; atraso: number } {
  if (enSilo(l)) return { texto: 'En silo', tono: 'gris', atraso: 0 };
  const atraso = diasAtraso(l, hoy, diasLiberacion);
  if (atraso > 0) return { texto: `Atrasado ${atraso} d`, tono: 'rojo', atraso };
  const tono = l.estado === 'liberado' ? 'verde' : l.estado === 'retenido' || l.estado === 'rechazado' ? 'rojo' : 'ambar';
  return { texto: nombre(l.estado), tono, atraso: 0 };
}

/**
 * Obs. 55 · vencimiento que se muestra: el del lote; si el granel no lo tiene, el que tendrán sus sacos
 * (fecha de producción + vida útil del producto), marcado como estimado.
 */
export function venceMostrado(l: { vence: string | null; fecha_produccion: string }, vidaUtilDias: number | null | undefined): { fecha: string | null; estimado: boolean } {
  if (l.vence) return { fecha: l.vence, estimado: false };
  const dias = Number(vidaUtilDias) || 0;
  if (dias <= 0) return { fecha: null, estimado: false };
  const f = new Date(`${l.fecha_produccion.slice(0, 10)}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + dias);
  return { fecha: f.toISOString().slice(0, 10), estimado: true };
}

/** Obs. 57 · sin nave: «Por ubicar» en gris; en rojo solo si el lote ya está liberado (se puede despachar y no se sabe dónde está). */
export function ubicacion(l: { presentacion: string; nave: string | null; estado: string }): { texto: string; tono: 'normal' | 'gris' | 'rojo' } | null {
  if (l.presentacion === 'granel') return null;
  if (l.nave?.trim()) return { texto: l.nave.trim(), tono: 'normal' };
  return { texto: 'Por ubicar', tono: l.estado === 'liberado' ? 'rojo' : 'gris' };
}

/**
 * Obs. 59 · orden de la tabla: cada lote de sacos envasado desde silo va sangrado debajo de su granel, si ese granel
 * está en la misma lista; lo demás queda en el orden recibido.
 */
export function anidarSacos<T extends { id: string }>(lotes: T[], origenDe: Map<string, { origenes: { id: string | null }[] }>): { lote: T; nivel: 0 | 1 }[] {
  const ids = new Set(lotes.map((l) => l.id));
  const padre = (l: T) => origenDe.get(l.id)?.origenes.find((o) => o.id && o.id !== l.id && ids.has(o.id))?.id ?? null;
  const hijos = new Map<string, T[]>();
  for (const l of lotes) {
    const p = padre(l);
    if (p) hijos.set(p, [...(hijos.get(p) ?? []), l]);
  }
  const r: { lote: T; nivel: 0 | 1 }[] = [];
  for (const l of lotes) {
    if (padre(l)) continue;
    r.push({ lote: l, nivel: 0 });
    for (const h of hijos.get(l.id) ?? []) r.push({ lote: h, nivel: 1 });
  }
  return r;
}

/** Obs. 59 · cabecera del grupo: «3 lotes · 230 sacos + 190 kg a granel». */
export function textoGrupo(lotes: { presentacion: string; saldo_unidades: number | null; saldo_kg: number }[]): string {
  const sacos = lotes.filter((l) => l.presentacion !== 'granel');
  const granel = lotes.filter((l) => l.presentacion === 'granel').reduce((t, l) => t + Number(l.saldo_kg), 0);
  const unidades = sacos.reduce((t, l) => t + Number(l.saldo_unidades ?? 0), 0);
  const unidad = sacos.every((l) => l.presentacion === 'big_bag_1200') ? (unidades === 1 ? 'big bag' : 'big bags')
    : sacos.every((l) => l.presentacion !== 'big_bag_1200') ? (unidades === 1 ? 'saco' : 'sacos') : 'unidades';
  const partes = [`${lotes.length} ${lotes.length === 1 ? 'lote' : 'lotes'}`];
  const carga = [sacos.length ? `${unidades.toLocaleString('es-BO')} ${unidad}` : '', granel > 0 ? `${Math.round(granel).toLocaleString('es-BO')} kg a granel` : ''].filter(Boolean).join(' + ');
  if (carga) partes.push(carga);
  return partes.join(' · ');
}

/** Obs. 60 · último movimiento en una línea corta: «Carga −406 sacos · hace 3 h». */
export function lineaMovimiento(texto: string, iso: string, ahora: number = Date.now()): string {
  return `${texto} · ${haceTexto(iso, ahora)}`;
}

/**
 * Obs. 54 · cifras de la semana sin contar dos veces el envasado: lo que pasa del granel a los sacos no es entrada
 * ni salida. Devuelve los movimientos sin los del envasado desde silo y los kg envasados (para decirlo aparte).
 */
export function sinEnvasado<T extends { envasado_silo_id?: string | null; kg: number }>(movs: T[]): { movs: T[]; envasadoKg: number } {
  // Los sacos entran (+) y el granel sale (−) por los mismos kg: se cuenta un solo lado.
  let entra = 0; let sale = 0;
  const resto: T[] = [];
  for (const m of movs) {
    if (!m.envasado_silo_id) { resto.push(m); continue; }
    if (Number(m.kg) > 0) entra += Number(m.kg); else sale -= Number(m.kg);
  }
  return { movs: resto, envasadoKg: Math.round(Math.max(entra, sale) * 10) / 10 };
}
