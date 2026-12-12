/**
 * Formulario «Nuevo pedido» (diseño Subframe «Nuevo pedido - v2 escritorio», paso 1 sin migración):
 * nombre del destino con su país, pedidos abiertos que se parecen al que se está cargando y su saldo sin programar.
 * Sin dependencias: se usa en el formulario, en la página y en las pruebas.
 */

const PAIS: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', PY: 'Paraguay', BR: 'Brasil' };
// Nombre en español de otros países (por ejemplo, el destino final del barco): lo da el propio entorno.
const nombreRegion = (c: string) => {
  try { return new Intl.DisplayNames(['es'], { type: 'region' }).of(c.toUpperCase()) ?? c; } catch { return c; }
};

export interface LugarConPais { nombre: string; ciudad: string | null; pais: string }

export function nombrePais(codigo: string | null | undefined): string {
  return codigo ? PAIS[codigo] ?? nombreRegion(codigo) : '';
}

/**
 * «Desaguadero, Perú» / «Paso fronterizo Desaguadero, Perú».
 * Quita el país si el nombre ya lo trae entre paréntesis («Desaguadero (Perú)») para no repetirlo.
 */
export function nombreLugar(u: LugarConPais): string {
  const pais = nombrePais(u.pais);
  let nombre = u.nombre.trim();
  if (pais) nombre = nombre.replace(new RegExp(`\\s*\\(${pais}\\)\\s*$`, 'i'), '').trim();
  return pais ? `${nombre}, ${pais}` : nombre;
}

/** Nombre corto del lugar para frases como «Se mide al llegar a Desaguadero». */
export function nombreCortoLugar(u: LugarConPais): string {
  const pais = nombrePais(u.pais);
  const sinPais = pais ? u.nombre.replace(new RegExp(`\\s*\\(${pais}\\)\\s*$`, 'i'), '') : u.nombre;
  return (u.ciudad?.trim() || sinPais).trim();
}

export interface PedidoAbierto {
  id: string;
  codigo: string;
  cliente_id: string;
  producto: string;
  toneladas: number | string;
  /** Envíos del programa (cualquier estado; los cancelados no cuentan). */
  envios?: { toneladas: number | string | null; estado: string }[] | null;
}

/** Toneladas del pedido que aún no están en ningún envío vivo del programa. */
export function toneladasSinProgramar(p: PedidoAbierto): number {
  const pedidas = Number(p.toneladas) || 0;
  const programadas = (p.envios ?? []).filter((e) => e.estado !== 'cancelado')
    .reduce((t, e) => t + (Number(e.toneladas) || 0), 0);
  return Math.max(0, Math.round((pedidas - programadas) * 100) / 100);
}

/** Pedidos abiertos del mismo cliente y producto (producto comparado sin mayúsculas ni espacios de más). */
export function pedidosParecidos<T extends PedidoAbierto>(abiertos: T[], clienteId: string, producto: string, excluir?: string | null): T[] {
  const prod = producto.trim().toLowerCase();
  if (!clienteId || !prod) return [];
  return abiertos.filter((p) => p.id !== excluir && p.cliente_id === clienteId && p.producto.trim().toLowerCase() === prod);
}

// ---------------------------------------------------------------------------
// Paso 2: presentación del pedido y pedidos desde la cotización
// ---------------------------------------------------------------------------

/** Mismos códigos que cargas_lote y tarifas_estiba. */
export const PRESENTACIONES = ['saco_50', 'granel', 'saco_40', 'big_bag_1200'] as const;
export type Presentacion = (typeof PRESENTACIONES)[number];
export const NOMBRE_PRESENTACION: Record<Presentacion, string> = {
  saco_50: 'Sacos de 50 kg', granel: 'Granel', saco_40: 'Sacos de 40 kg', big_bag_1200: 'Big bag 1.200 kg',
};
export const esPresentacion = (v: unknown): v is Presentacion => typeof v === 'string' && (PRESENTACIONES as readonly string[]).includes(v);

/** Texto libre («Sacos de 50 kg», «Granel», «Big bag») → código; igual que presentacion_codigo() en la base. */
export function presentacionDeTexto(texto: string | null | undefined): Presentacion | null {
  const t = (texto ?? '').trim().toLowerCase();
  if (!t) return null;
  if (esPresentacion(t)) return t;
  if (t.includes('granel')) return 'granel';
  if (/big\s*-?\s*bag|maxi\s*saco|1[.,]?200/.test(t)) return 'big_bag_1200';
  if (/(^|\D)40\s*kg/.test(t)) return 'saco_40';
  if (/(^|\D)50\s*kg/.test(t) || t.includes('saco')) return 'saco_50';
  return null;
}

export interface LineaCotizacion { producto: string; toneladas: number; presentacion: string | null; pedidoEstado: string | null }
export interface CotizacionAprobada {
  id: string;
  codigo: string;
  cliente_id: string;
  incoterm: string;
  lugar_id: string | null;
  lugar: LugarConPais | null;
  despacho_desde: string | null;
  despacho_hasta: string | null;
  /** Estado del pedido que la cotización ya tiene (null = ninguno). */
  pedidoEstado: string | null;
  lineas: LineaCotizacion[];
}

/** Aprobadas que aún pueden generar pedido: sin pedido vivo (los cancelados no cuentan). */
export function cotizacionesLibres<T extends CotizacionAprobada>(lista: T[]): T[] {
  const vivo = (e: string | null) => e != null && e !== 'cancelado';
  return lista.filter((c) => !vivo(c.pedidoEstado) && !c.lineas.some((l) => vivo(l.pedidoEstado)));
}

// ---------------------------------------------------------------------------
// Paso 3: plazo del pedido (respuesta de plazo_pedido en la base)
// ---------------------------------------------------------------------------

export interface Plazo {
  hoy: string;
  fecha_limite: string;
  pais_destino: string | null;
  destino: string | null;
  dias_recepcion: number[];
  /** Último día en que el cliente puede recibir, hasta la fecha límite (null si no hay ninguno en 14 días). */
  llegada: string | null;
  /** Por qué la fecha límite no sirve para recibir: «domingo», «feriado: …», «el cliente no recibe ese día». */
  limite_no_recibe: string | null;
  ruta: string | null;
  dias_transito: number | null;
  /** true: días de viaje calculados con las horas de Google (no anotados en la ruta). */
  transito_estimado: boolean | null;
  ultimo_dia_carga: string | null;
  dias_carga: number | null;
  feriados: { fecha: string; pais: string; nombre: string }[];
}

export type NivelPlazo = 'ok' | 'justo' | 'no_alcanza' | 'sin_ruta';

/** Semáforo del plazo: no alcanza si el último día de carga ya pasó; justo si quedan 2 días de carga o menos. */
export function nivelPlazo(p: Plazo): NivelPlazo {
  if (!p.ultimo_dia_carga) return 'sin_ruta';
  if (p.ultimo_dia_carga < p.hoy || (p.dias_carga ?? 0) === 0) return 'no_alcanza';
  return (p.dias_carga ?? 0) <= 2 ? 'justo' : 'ok';
}

const DIAS_CORTOS = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
/** «sáb 11 dic». */
export function diaCorto(f: string): string {
  const d = new Date(`${f}T12:00:00Z`);
  const mes = d.toLocaleDateString('es-BO', { month: 'short', timeZone: 'UTC' }).replace('.', '');
  return `${DIAS_CORTOS[(d.getUTCDay() + 6) % 7]} ${d.getUTCDate()} ${mes}`;
}

/** «lunes a sábado», «lunes a viernes», «lun, mié, vie». */
export function textoDiasRecepcion(dias: number[]): string {
  const o = [...new Set(dias)].filter((x) => x >= 1 && x <= 7).sort((a, b) => a - b);
  const largos = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  if (o.length === 0) return '—';
  if (o.length === 7) return 'todos los días';
  const seguidos = o.every((x, i) => i === 0 || x === o[i - 1]! + 1);
  if (seguidos && o.length >= 3) return `${largos[o[0]! - 1]} a ${largos[o.at(-1)! - 1]}`;
  return o.map((x) => DIAS_CORTOS[x - 1]).join(', ');
}
