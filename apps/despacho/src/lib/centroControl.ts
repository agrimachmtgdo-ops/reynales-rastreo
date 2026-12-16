/**
 * Centro de control de extrusoras (INDREY IoT · E1). Lógica pura de la vista en vivo: qué estado mostrar y cómo
 * escribir horas y tiempos. La página la usa con lo que devuelve iot_centro_control (migración 20280312000100).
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

/** Sin un envío nuevo en este tiempo se muestra «Sin conexión» y el reloj se detiene (el ESP32 manda cada 15 s). */
export const SIN_SENAL_S = 45;

export type Vista = { clave: 'operando' | 'detenida' | 'falla' | 'sin-senal' | 'sin-datos'; texto: string };

/** Estado a mostrar: sin conexión manda sobre el último estado recibido, porque ese estado ya puede no ser cierto. */
export function vistaEstado(f: Pick<FilaCentro, 'state' | 'edad_s'>): Vista {
  if (f.state == null || f.edad_s == null) return { clave: 'sin-datos', texto: 'Sin datos aún' };
  if (f.edad_s > SIN_SENAL_S) return { clave: 'sin-senal', texto: 'Sin conexión' };
  switch (f.state) {
    case 'RUNNING': return { clave: 'operando', texto: 'Operando' };
    case 'STOPPED': return { clave: 'detenida', texto: 'Detenida' };
    case 'FAULT': return { clave: 'falla', texto: 'Falla' };
    default: return { clave: 'sin-senal', texto: 'Sin conexión' };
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

/** Reloj «hh:mm:ss»; las horas pueden pasar de 24 («26:03:10»). */
export function reloj(segundos: number | null | undefined): string {
  if (segundos == null || !Number.isFinite(segundos)) return '—';
  const s = Math.max(0, Math.floor(segundos));
  const dos = (n: number) => String(n).padStart(2, '0');
  return `${dos(Math.floor(s / 3600))}:${dos(Math.floor((s % 3600) / 60))}:${dos(s % 60)}`;
}

/**
 * Cuenta en vivo entre envíos del ESP32. `edadS` es la edad del último envío al leer la base y `transcurridoS` lo que
 * pasó desde esa lectura en el navegador. Si el envío ya es más viejo que SIN_SENAL_S, el conteo se detiene en ese
 * punto: no se cuenta tiempo que el ESP32 no confirmó.
 */
export function cuentaEnVivo(baseS: number, edadS: number, transcurridoS: number): { segundos: number; conectado: boolean } {
  const t = Math.max(0, transcurridoS);
  const margen = Math.max(0, SIN_SENAL_S - edadS);
  return { segundos: baseS + Math.min(t, margen), conectado: edadS + t <= SIN_SENAL_S };
}

/* ── Pantalla propia del diseño aprobado (lienzo 16-dic-2026, versión 1797390933-a4c9) ─────────────────────────── */

/** Datos de placa que dio Ronald (16-dic-2026), por número de extrusora. La potencia también está en equipos_planta. */
export const PLACAS: Record<number, { codigo: string; motor: string; corrienteNominalA: number; tensionV: number }> = {
  1: { codigo: 'EXT-001', motor: 'WEG W22', corrienteNominalA: 216, tensionV: 380 },
  2: { codigo: 'EXT-002', motor: 'Siemens 1LG4', corrienteNominalA: 240, tensionV: 400 },
};

/** Servicios por horómetro aprobados por Ronald el 16-dic-2026. */
export const SERVICIOS = [
  { clave: 'engrase', nombre: 'Engrase de motor', cadaH: 500 },
  { clave: 'aceite', nombre: 'Cambio de aceite', cadaH: 1000 },
] as const;

/**
 * Próximo servicio por horómetro. Sin registro del último servicio hecho, se cuenta en múltiplos exactos del intervalo
 * (500, 1.000, 1.500 h…). «Pronto» cuando falta el 10 % del intervalo o menos.
 */
export function proximoServicio(horasTotal: number | null | undefined, cadaH: number):
  { proximoH: number; faltanH: number; avancePct: number; pronto: boolean } | null {
  if (horasTotal == null || !Number.isFinite(horasTotal) || horasTotal < 0 || cadaH <= 0) return null;
  const proximoH = (Math.floor(horasTotal / cadaH) + 1) * cadaH;
  const faltanH = proximoH - horasTotal;
  return { proximoH, faltanH, avancePct: Math.round(((cadaH - faltanH) / cadaH) * 100), pronto: faltanH <= cadaH * 0.1 };
}

/**
 * Arranques del día a partir del resumen por minuto (orden de minuto). Un arranque es pasar de no estar en marcha a
 * tener muestras en marcha. Un minuto parcial cambia de estado; dos cambios dentro del mismo minuto cuentan como uno.
 * Los minutos sin datos (sin conexión) no cambian el estado.
 */
export function arranquesDesdeMinutos(
  minutos: { muestras: number; muestras_marcha: number }[],
  enMarchaAntes: boolean,
): number {
  let enMarcha = enMarchaAntes;
  let n = 0;
  for (const m of minutos) {
    if (!(m.muestras > 0)) continue;
    const previo = enMarcha;
    if (m.muestras_marcha > 0 && !previo) n += 1;
    enMarcha = m.muestras_marcha >= m.muestras ? true : m.muestras_marcha === 0 ? false : !previo;
  }
  return n;
}

/** Estado en vivo de una fila, segundos después de leer la base en el navegador. */
export function estadoVivo(
  f: Pick<FilaCentro, 'state' | 'edad_s'> & { enEstadoS: number | null; marchaHoyS: number | null; horas_hoy?: number | null },
  transcurridoS: number,
): { vista: Vista; conectado: boolean; enEstadoS: number | null; marchaHoyS: number | null; edadS: number | null } {
  const edad = f.edad_s ?? Infinity;
  const vista = vistaEstado({ state: f.state, edad_s: f.edad_s == null ? null : f.edad_s + transcurridoS });
  const conectado = vista.clave !== 'sin-senal' && vista.clave !== 'sin-datos';
  const enEstadoS = f.enEstadoS == null ? null : cuentaEnVivo(f.enEstadoS, edad, transcurridoS).segundos;
  const marchaHoyS = f.marchaHoyS == null ? (f.horas_hoy == null ? null : f.horas_hoy * 3600)
    : f.state === 'RUNNING' ? cuentaEnVivo(f.marchaHoyS, edad, transcurridoS).segundos : f.marchaHoyS;
  return { vista, conectado, enEstadoS, marchaHoyS, edadS: f.edad_s == null ? null : Math.round(f.edad_s + transcurridoS) };
}

const DIAS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
/** «Mié 16 dic 2026 · 10:04:12» en hora de La Paz (UTC−4). */
export function fechaHoraLaPaz(ms: number): string {
  const d = new Date(ms - 4 * 3_600_000);
  return `${DIAS[d.getUTCDay()]} ${d.getUTCDate()} ${MESES[d.getUTCMonth()]} ${d.getUTCFullYear()} · ${d.toISOString().slice(11, 19)}`;
}

/** Número con coma decimal y punto de miles: 4.782 · 14,9. */
export function numero(n: number, decimales = 0): string {
  return n.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
}
