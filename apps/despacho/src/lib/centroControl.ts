/**
 * Centro de control de extrusoras (INDREY IoT · E1). Lógica pura de la vista en vivo: qué estado mostrar y cómo
 * escribir horas y tiempos. La página la usa con lo que devuelve iot_centro_control (migración 20280306000100).
 * Diseño aprobado el 16-dic-2026 (lienzo «Centro de control», paleta revisada): color fuerte solo para estados.
 */

export type EstadoMaquina = 'RUNNING' | 'STOPPED' | 'FAULT' | 'UNKNOWN';

export interface FilaCentro {
  equipo_id: string;
  nombre: string;
  potencia_kw: number | null;
  capacidad_kg_h: number | null;
  dispositivo: string;
  firmware: string | null;
  ultimo_contacto: string | null;
  captured_at: string | null;
  received_at: string | null;
  state: EstadoMaquina | null;
  estado_desde: string | null;
  edad_s: number | null;
  horas_total: number | null;
  horas_hoy: number | null;
  corriente_a: number | null;
  tension_v: number | null;
  potencia_actual_kw: number | null;
  fp: number | null;
  temperatura_c: number | null;
  variador_hz: number | null;
}

/** Sin una lectura nueva en este tiempo se muestra «Sin señal» (el ESP32 manda cada 15 s). */
export const SIN_SENAL_S = 30;

export type Vista = { clave: 'operando' | 'detenida' | 'falla' | 'sin-senal' | 'sin-datos'; texto: string };

/** Estado a mostrar: sin señal manda sobre el último estado recibido, porque ese estado ya puede no ser cierto. */
export function vistaEstado(f: Pick<FilaCentro, 'state' | 'edad_s'>): Vista {
  if (f.state == null || f.edad_s == null) return { clave: 'sin-datos', texto: 'Sin datos aún' };
  if (f.edad_s > SIN_SENAL_S) return { clave: 'sin-senal', texto: 'Sin señal' };
  switch (f.state) {
    case 'RUNNING': return { clave: 'operando', texto: 'Operando' };
    case 'STOPPED': return { clave: 'detenida', texto: 'Detenida' };
    case 'FAULT': return { clave: 'falla', texto: 'Falla' };
    default: return { clave: 'sin-senal', texto: 'Sin señal' };
  }
}

/** «2 h 05 min», «12 min», «40 s». */
export function duracion(segundos: number): string {
  const s = Math.max(0, Math.floor(segundos));
  if (s < 60) return `${s} s`;
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (h === 0) return `${m} min`;
  if (h < 48) return `${h} h ${String(m).padStart(2, '0')} min`;
  return `${Math.floor(h / 24)} d ${h % 24} h`;
}

/** Tiempo en el estado actual, contado desde estado_desde hasta «ahora». */
export function tiempoEnEstado(estadoDesde: string | null, ahora: Date): string | null {
  if (!estadoDesde) return null;
  const t = Date.parse(estadoDesde);
  if (Number.isNaN(t)) return null;
  return duracion((ahora.getTime() - t) / 1000);
}

/** Horas con un decimal y coma: 10,0 h. Vacío → «—». */
export function horas(n: number | null | undefined): string {
  if (n == null || !Number.isFinite(n)) return '—';
  return `${n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} h`;
}

/** Número con unidad o «—» si el sensor aún no existe (E2/E3). */
export function valor(n: number | null | undefined, unidad: string, decimales = 0): string {
  if (n == null || !Number.isFinite(n)) return '—';
  return `${n.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales })} ${unidad}`;
}

/** Hora de La Paz (UTC−4) «hh:mm:ss» de una marca de tiempo. */
export function horaLaPaz(iso: string | null): string {
  if (!iso) return '—';
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return '—';
  return new Date(t - 4 * 3_600_000).toISOString().slice(11, 19);
}
