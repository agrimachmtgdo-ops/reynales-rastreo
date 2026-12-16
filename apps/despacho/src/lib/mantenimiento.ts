/** T3b: mantenimiento preventivo por horas de marcha o por días (lo calcula la base en mantenimiento_planta). */
export type EstadoMant = 'vencida' | 'semana' | 'al_dia';

export interface TareaMant {
  id: string; nombre: string; cada_horas: number | null; cada_dias: number | null; activo: boolean;
  equipo_id: string; equipo: string; linea_id: string; linea: string;
  horas: number; dias: number; pct: number; dias_restantes: number | null; vence_por: 'horas' | 'dias';
  vence_fecha: string | null; estado: EstadoMant; desde: string;
  ultimo: { hecho_en: string; horas_marcha: number | null } | null;
  /** De dónde salen las horas: el horómetro del ESP32 (extrusoras con datos del motor cargados) o los turnos. */
  fuente?: 'esp32' | 'turnos';
}
export interface HechoMant { id: string; tarea: string; hecho_en: string; horas_marcha: number | null; dias: number | null; jefe: string | null; nota: string | null; en_parada: boolean }
export interface ParadaPlanificada { id: string; inicio: string; fin: string | null; turno: string; fecha: string; motivo: string | null }

export const ESTADO_MANT: Record<EstadoMant, { texto: string; clase: string }> = {
  vencida: { texto: 'Vencida', clase: 'rojo' },
  semana: { texto: 'Esta semana', clase: 'oro' },
  al_dia: { texto: 'Al día', clase: 'verde' },
};

const num = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });

/** «300 h o 30 días», «7 días», «500 h». */
export function frecuenciaTexto(t: Pick<TareaMant, 'cada_horas' | 'cada_dias'>): string {
  const h = t.cada_horas != null ? `${num(t.cada_horas)} h` : '';
  const d = t.cada_dias != null ? `${t.cada_dias} ${t.cada_dias === 1 ? 'día' : 'días'}` : '';
  return h && d ? `${h} o ${d}` : h || d;
}

/** Debajo de la barra: «312 h · 22 días», «6 de 7 días», «390 de 500 h». */
export function avanceTexto(t: Pick<TareaMant, 'cada_horas' | 'cada_dias' | 'horas' | 'dias'>): string {
  if (t.cada_horas != null && t.cada_dias != null) return `${num(t.horas)} h · ${t.dias} ${t.dias === 1 ? 'día' : 'días'}`;
  if (t.cada_horas != null) return `${num(t.horas)} de ${num(t.cada_horas)} h`;
  return `${t.dias} de ${t.cada_dias} días`;
}

/** Pastilla de estado: «Vencida», «Vence vie 5/12», «~3 días» (por horas, estimado) o «Al día». */
export function estadoTexto(t: Pick<TareaMant, 'estado' | 'vence_fecha' | 'vence_por' | 'dias_restantes'>): string {
  if (t.estado === 'vencida') return 'Vencida';
  if (t.estado === 'al_dia') return 'Al día';
  if (t.vence_por === 'horas') return t.dias_restantes != null ? `~${t.dias_restantes} ${t.dias_restantes === 1 ? 'día' : 'días'}` : 'Esta semana';
  if (!t.vence_fecha) return 'Esta semana';
  const d = new Date(`${t.vence_fecha}T12:00:00Z`);
  const dia = d.toLocaleDateString('es-BO', { weekday: 'short', timeZone: 'UTC' }).replace('.', '');
  return `Vence ${dia} ${d.getUTCDate()}/${d.getUTCMonth() + 1}`;
}

/** Horas que faltan para una tarea por horas (0 si ya venció); null si la tarea no va por horas. */
export function faltanHoras(t: Pick<TareaMant, 'cada_horas' | 'horas'>): number | null {
  if (t.cada_horas == null) return null;
  return Math.max(0, Math.round((Number(t.cada_horas) - Number(t.horas)) * 10) / 10);
}

/** Ancho de la barra (0 a 100). */
export const anchoBarra = (pct: number) => Math.max(2, Math.min(100, Math.round(Number(pct) || 0)));

/** Lee «1.200» o «12,5» (horas) como número; null si está vacío y NaN si no es número. */
export function leerNumero(texto: string | null | undefined): number | null {
  const v = (texto ?? '').trim();
  if (!v) return null;
  if (/^\d{1,3}(\.\d{3})+(,\d+)?$/.test(v)) return Number(v.replace(/\./g, '').replace(',', '.'));
  return Number(v.replace(',', '.'));
}
