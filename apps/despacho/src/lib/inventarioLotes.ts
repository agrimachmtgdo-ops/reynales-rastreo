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
    const dia = `${turno.fecha.slice(8, 10)}/${turno.fecha.slice(5, 7)}`;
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
