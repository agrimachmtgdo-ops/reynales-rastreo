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
  /** Segundos de marcha hoy (La Paz) hasta la última muestra: solo los aumentos del horómetro (migración 20280318000100). */
  marcha_hoy_s?: number | null;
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

/**
 * Número de cada extrusora: el que lleva en su nombre («Extrusora - 2» → 2), para que la placa (PLACAS) y el enlace
 * correspondan al motor real aunque cambie el orden de la lista. Las que no traen número toman el primero libre.
 */
export function numerarExtrusoras<T extends { nombre: string }>(lista: T[]): (T & { n: number })[] {
  const usados = new Set<number>();
  const propio = lista.map((e) => {
    const m = /(\d+)\s*$/.exec(e.nombre.trim());
    const n = m ? Number(m[1]) : NaN;
    if (Number.isInteger(n) && n > 0 && !usados.has(n)) { usados.add(n); return n; }
    return null;
  });
  let libre = 1;
  const salida = lista.map((e, i) => {
    let n = propio[i];
    if (n == null) {
      while (usados.has(libre)) libre += 1;
      n = libre;
      usados.add(n);
    }
    return { ...e, n };
  });
  return salida.sort((a, b) => a.n - b.n);
}

/**
 * Reloj de una fila en el instante de la lectura, sin consultas extra: en el estado actual, desde estado_desde hasta la
 * última muestra, y de marcha hoy, lo que sumó la base (marcha_hoy_s). A los dos se suma lo transcurrido desde que llegó
 * la última muestra, hasta 45 s: sin envíos nuevos el reloj se detiene («Sin conexión») y no inventa horas.
 */
export function relojDeFila(f: Pick<FilaCentro, 'state' | 'edad_s' | 'captured_at' | 'estado_desde' | 'marcha_hoy_s'>):
  { enEstadoS: number | null; marchaHoyS: number | null } {
  const extra = f.edad_s == null ? 0 : Math.min(Math.max(0, f.edad_s), SIN_SENAL_S);
  const enEstadoS = f.estado_desde && f.captured_at
    ? Math.max(0, (Date.parse(f.captured_at) - Date.parse(f.estado_desde)) / 1000) + extra : null;
  const marchaHoyS = f.marcha_hoy_s == null ? null : f.marcha_hoy_s + (f.state === 'RUNNING' ? extra : 0);
  return { enEstadoS, marchaHoyS };
}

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

/* ── Paradas del turno (migración 20280317000100: el ESP32 marca la parada, el jefe de turno pone el motivo) ── */

/** Una parada de 1 minuto o más que marcó el ESP32 (tabla iot_paradas), con el nombre de su motivo. */
export interface ParadaIot {
  id: string;
  equipo_id: string;
  inicio: string;
  fin: string | null;
  con_falla: boolean;
  motivo_id: string | null;
  motivo: string | null;
  nota: string | null;
  evento_turno_id: string | null;
  evento_anulado: boolean;
  turno_aviso: string | null;
}

/** Se muestran las paradas de 1 minuto o más (pedido de Ronald, 16-dic); una abierta aparece al cumplir el minuto. */
export const PARADA_MINIMA_S = 60;

/** Segundos que dura la parada; si sigue abierta, hasta «ahora». */
export function duracionParadaS(p: Pick<ParadaIot, 'inicio' | 'fin'>, ahoraMs: number): number {
  const fin = p.fin ? Date.parse(p.fin) : ahoraMs;
  return Math.max(0, (fin - Date.parse(p.inicio)) / 1000);
}

/** «1 min», «3 min 55 s», «1 h 05 min». */
export function duracionParada(segundos: number): string {
  const s = Math.max(0, Math.floor(segundos));
  if (s < 60) return `${s} s`;
  if (s >= 3600) return duracion(s);
  const resto = s % 60;
  return resto ? `${Math.floor(s / 60)} min ${resto} s` : `${Math.floor(s / 60)} min`;
}

/** Solo las de 1 minuto o más, de la más reciente a la más antigua. */
export function paradasVisibles<T extends Pick<ParadaIot, 'inicio' | 'fin'>>(lista: T[], ahoraMs: number): T[] {
  return lista
    .filter((p) => duracionParadaS(p, ahoraMs) >= PARADA_MINIMA_S)
    .sort((a, b) => Date.parse(b.inicio) - Date.parse(a.inicio));
}

/** Cuántas paradas tuvo un equipo y cuánto tiempo estuvo parado en total (segundos). */
export function resumenParadas(lista: Pick<ParadaIot, 'equipo_id' | 'inicio' | 'fin'>[], equipoId: string, ahoraMs: number):
  { cantidad: number; segundos: number } {
  const del = paradasVisibles(lista.filter((p) => p.equipo_id === equipoId), ahoraMs);
  return { cantidad: del.length, segundos: del.reduce((t, p) => t + duracionParadaS(p, ahoraMs), 0) };
}

export type EstadoTurnoParada = { clave: 'sin-motivo' | 'en-turno' | 'al-terminar' | 'pendiente'; texto: string };

/** Dónde está la parada respecto al turno: sin motivo, ya en el turno, pasa al terminar, o pendiente con su razón. */
export function estadoTurnoParada(p: Pick<ParadaIot, 'motivo_id' | 'fin' | 'evento_turno_id' | 'evento_anulado' | 'turno_aviso'>): EstadoTurnoParada {
  if (!p.motivo_id) return { clave: 'sin-motivo', texto: 'Motivo por asignar' };
  if (p.evento_turno_id && !p.evento_anulado) return { clave: 'en-turno', texto: 'En el turno' };
  if (p.turno_aviso) return { clave: 'pendiente', texto: p.turno_aviso };
  if (!p.fin) return { clave: 'al-terminar', texto: 'Pasa al turno al terminar' };
  return { clave: 'pendiente', texto: 'Pendiente de pasar al turno' };
}
