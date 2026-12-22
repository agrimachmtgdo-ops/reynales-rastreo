// Módulo Tipo de cambio (T2): tipos y cálculos sin dependencias, para la pantalla y sus pruebas.

/** Lo que devuelve la función estado_tipo_cambio() de Supabase. */
export interface EstadoTipoCambio {
  hoy: string;
  valor_hoy: number | null;
  tiene_hoy: boolean;
  fuente_hoy: 'bcb' | 'manual' | null;
  fecha_valor: string | null;
  manana: number | null;
  en_revision: number;
  ultima_lectura: { leido_en: string; ok: boolean; mensaje: string | null } | null;
  ultima_lectura_ok: string | null;
  alerta: boolean;
}

export interface DiaTipoCambio {
  fecha: string;
  bs_por_usd: number;
  fuente: 'bcb' | 'manual';
  fecha_corte: string | null;
  valor_bcb: number | null;
  motivo: string | null;
  actualizado_por?: string | null;
}

export interface RevisionTipoCambio {
  fecha: string;
  bs_por_usd: number;
  anterior: number | null;
  variacion_pct: number | null;
}

export interface Bitacora {
  id: number;
  fecha: string;
  accion: 'alta' | 'cambio' | 'baja';
  valor_anterior: number | null;
  valor_nuevo: number | null;
  fuente: string | null;
  motivo: string | null;
  usuario_id: string | null;
  registrado_en: string;
}

export interface Lectura {
  id: number;
  leido_en: string;
  ok: boolean;
  valor: number | null;
  fecha_vigencia: string | null;
  dias_nuevos: number;
  dias_revision: number;
  mensaje: string | null;
}

/** Convierte la respuesta de Supabase (números pueden venir como texto). */
export function leerEstado(d: unknown): EstadoTipoCambio | null {
  if (!d || typeof d !== 'object') return null;
  const e = d as Record<string, unknown>;
  const n = (v: unknown) => (v === null || v === undefined || v === '' ? null : Number(v));
  const ul = e.ultima_lectura as Record<string, unknown> | null | undefined;
  return {
    hoy: String(e.hoy ?? ''),
    valor_hoy: n(e.valor_hoy),
    tiene_hoy: e.tiene_hoy === true,
    fuente_hoy: e.fuente_hoy === 'bcb' || e.fuente_hoy === 'manual' ? e.fuente_hoy : null,
    fecha_valor: (e.fecha_valor as string | null) ?? null,
    manana: n(e.manana),
    en_revision: Number(e.en_revision ?? 0) || 0,
    ultima_lectura: ul ? { leido_en: String(ul.leido_en), ok: ul.ok === true, mensaje: (ul.mensaje as string | null) ?? null } : null,
    ultima_lectura_ok: (e.ultima_lectura_ok as string | null) ?? null,
    alerta: e.alerta === true,
  };
}

/** «12,07» (2 a 4 decimales, sin ceros de más). */
export function formatoTc(v: number | null | undefined): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return '—';
  return v.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 4 });
}

/** Lee «12,07» o «12.07»; null si no es un número entre 1 y 50. */
export function leerTc(t: unknown): number | null {
  if (typeof t !== 'string' || t.trim() === '') return null;
  const n = Number(t.trim().replace(/\s/g, '').replace(',', '.'));
  return Number.isFinite(n) && n >= 1 && n <= 50 ? n : null;
}

/** Variación del último día contra el anterior de la lista (ordenada de la más antigua a la más nueva). */
export function variacion(dias: { fecha: string; bs_por_usd: number }[], hasta: string): { anterior: number; dif: number; pct: number } | null {
  const previos = dias.filter((d) => d.fecha <= hasta);
  if (previos.length < 2) return null;
  const hoy = previos[previos.length - 1]!.bs_por_usd;
  const anterior = previos[previos.length - 2]!.bs_por_usd;
  if (!anterior) return null;
  return { anterior, dif: hoy - anterior, pct: ((hoy - anterior) / anterior) * 100 };
}

/** Texto con signo: «+0,04», «−0,10». */
export function conSigno(v: number, decimales = 2): string {
  const t = Math.abs(v).toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
  return v > 0 ? `+${t}` : v < 0 ? `−${t}` : t;
}

export const RANGOS = [['30', '30 días', 30], ['90', '90 días', 90], ['todo', 'Todo', null]] as const;
export type Rango = (typeof RANGOS)[number][0];

/** Días del gráfico según el rango, hasta la fecha dada (incluida). */
export function diasDelRango<T extends { fecha: string }>(dias: T[], hasta: string, rango: Rango): T[] {
  const previos = dias.filter((d) => d.fecha <= hasta);
  const r = RANGOS.find(([v]) => v === rango);
  return r && r[2] ? previos.slice(-r[2]) : previos;
}

/** Máximo y mínimo con su fecha (el primero que aparece si se repite). */
export function extremos(dias: { fecha: string; bs_por_usd: number }[]) {
  if (!dias.length) return null;
  let max = dias[0]!, min = dias[0]!;
  for (const d of dias) {
    if (d.bs_por_usd > max.bs_por_usd) max = d;
    if (d.bs_por_usd < min.bs_por_usd) min = d;
  }
  return { max, min };
}

/** Meses (AAAA-MM) con datos, del más nuevo al más antiguo, para elegir el historial. */
export function mesesConDatos(dias: { fecha: string }[]): string[] {
  return [...new Set(dias.map((d) => d.fecha.slice(0, 7)))].sort().reverse();
}

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
/** «2026-12» → «Diciembre 2026». */
export function nombreMes(m: string): string {
  const [a, mm] = m.split('-');
  const n = MESES[Number(mm) - 1] ?? '';
  return `${n.charAt(0).toUpperCase()}${n.slice(1)} ${a}`;
}

/** Fecha y hora de La Paz, corta: «Hoy 03:26», «Ayer 22:00» o «02/12 20:18». */
export function cuando(iso: string, hoy: string): string {
  const d = new Date(iso);
  const dia = d.toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const hora = d.toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });
  const ayer = new Date(`${hoy}T12:00:00Z`);
  ayer.setUTCDate(ayer.getUTCDate() - 1);
  if (dia === hoy) return `Hoy ${hora}`;
  if (dia === ayer.toISOString().slice(0, 10)) return `Ayer ${hora}`;
  return `${dia.slice(8, 10)}/${dia.slice(5, 7)}/${dia.slice(0, 4)} ${hora}`;
}

/** Próxima lectura programada (19:00, 22:00 y 07:00 de La Paz) después de la hora dada. */
export function proximaLectura(ahora: Date): string {
  const h = Number(ahora.toLocaleTimeString('en-GB', { timeZone: 'America/La_Paz', hour: '2-digit', hour12: false }));
  if (h < 7) return 'hoy 07:00';
  if (h < 19) return 'hoy 19:00';
  if (h < 22) return 'hoy 22:00';
  return 'mañana 07:00';
}
