/**
 * Centro de control de extrusoras (INDREY IoT · E1). Lógica pura de la vista en vivo: qué estado mostrar y cómo
 * escribir horas y tiempos. La página la usa con lo que devuelve iot_centro_control (migración 20280312000100).
 * Diseño aprobado el 16-dic-2026 (lienzo «Centro de control», paleta revisada): color fuerte solo para estados.
 */
import { diaCortoBo } from './fechas.ts';
import type { TareaMant } from './mantenimiento';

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
  /** Datos del motor cargados con el ESP32 (migración 20280319000100). */
  horometro_placa_h?: number | null;
  /** Horómetro de placa más las horas de marcha medidas por el ESP32 desde que se cargó. */
  horas_motor?: number | null;
  /** Engrase (500 h) y cambio de aceite (1.000 h) con horas del ESP32, con su avance y estado. */
  mantenimiento?: TareaMant[];
}

/**
 * Lectura del analizador CHINT (E2): con el medidor sin conectar o sin tensión llega ~2 V y 0 A como si fuera real
 * (auditoría del 21-dic: 14 h así). Por debajo de esta tensión entre fases la lectura no se muestra ni se usa.
 */
export const TENSION_MIN_V = 300;

/** ok = lectura creíble · sin-tension = el medidor marca menos de TENSION_MIN_V · sin-dato = no llegó lectura eléctrica. */
export type EstadoMedidor = 'ok' | 'sin-tension' | 'sin-dato';

export function estadoMedidor(f: Pick<FilaCentro, 'tension_v' | 'corriente_a' | 'potencia_actual_kw' | 'fp'>): EstadoMedidor {
  if (f.tension_v == null && f.corriente_a == null && f.potencia_actual_kw == null && f.fp == null) return 'sin-dato';
  if (f.tension_v == null || !(f.tension_v >= TENSION_MIN_V)) return 'sin-tension';
  return 'ok';
}

/** La fila con sus lecturas eléctricas solo si el medidor tiene tensión; si no, vacías: nunca 0 A como si fuera real. */
export function conLecturaValida<T extends FilaCentro>(f: T): T & { medidor: EstadoMedidor } {
  const medidor = estadoMedidor(f);
  if (medidor === 'ok') return { ...f, medidor };
  return { ...f, medidor, corriente_a: null, tension_v: null, potencia_actual_kw: null, fp: null };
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

/** «Mié 16/12/2026 · 10:04:12» en hora de La Paz (UTC−4). */
export function fechaHoraLaPaz(ms: number): string {
  const d = new Date(ms - 4 * 3_600_000);
  return `${diaCortoBo(d.toISOString().slice(0, 10))} · ${d.toISOString().slice(11, 19)}`;
}

/** Número con coma decimal y punto de miles: 4.782 · 14,9. */
export function numero(n: number, decimales = 0): string {
  return n.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
}

/* ── Paradas: el ESP32 marca la parada (1 minuto o más) y el jefe de turno la anota en el módulo Turno.
   El Centro de control no registra nada: compara las dos y calcula la variación (pedido de Ronald, 16-dic). ── */

/** Una parada de 1 minuto o más que marcó el ESP32 (tabla iot_paradas). */
export interface ParadaIot {
  id: string;
  equipo_id: string;
  inicio: string;
  fin: string | null;
  con_falla: boolean;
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

/** El módulo Turno pide paradas de 10 minutos o más; las más cortas no se anotan allí. */
export const PARADA_TURNO_MIN_S = 600;
/** La variación se resalta en ámbar desde 5 minutos (pedido de Ronald, 16-dic). */
export const VARIACION_ALERTA_S = 300;

/** Parada que el jefe anotó en el módulo Turno (eventos_turno tipo «parada», sin anular). */
export interface ParadaTurnoIot {
  id: string;
  turno_id: string;
  linea_id: string;
  equipo_id: string | null;
  inicio: string | null;
  fin: string | null;
  minutos: number | null;
  motivo: string | null;
}

/** Turno de una línea (turnos_planta) con el nombre de su horario. */
export interface TurnoIot { id: string; linea_id: string; nombre: string; abierto_en: string; cerrado_en: string | null }

/** Extrusora con ESP32: su línea y desde cuándo manda datos. */
export interface EquipoIot { equipo_id: string; linea_id: string; desde_datos: string | null }

export type EstadoComparacion =
  | 'comparada' | 'no-reportada' | 'corta' | 'en-curso' | 'no-marcada' | 'sin-datos' | 'sin-hora' | 'prueba';

export interface FilaComparacion {
  clave: string;
  /** null: el jefe anotó la parada para la línea, sin extrusora. */
  equipo_id: string | null;
  linea_id: string;
  inicio: string | null;
  fin: string | null;
  esp32S: number | null;
  reportadoS: number | null;
  /** Tiempo reportado − tiempo del ESP32 (positivo: el jefe anotó más). */
  variacionS: number | null;
  motivos: string[];
  estado: { clave: EstadoComparacion; texto: string };
  resaltar: boolean;
  turno_id: string | null;
  con_falla: boolean;
}

export interface TotalTurno {
  turno_id: string | null;
  nombre: string;
  linea_id: string | null;
  esp32S: number;
  reportadoS: number;
  variacionS: number;
}

const ms = (iso: string) => Date.parse(iso);

/** Tiempo que el jefe reportó: sus minutos; si no los puso, de inicio a fin (o hasta ahora si sigue abierta). */
export function reportadoParadaS(p: Pick<ParadaTurnoIot, 'inicio' | 'fin' | 'minutos'>, ahoraMs: number): number | null {
  if (p.minutos != null) return p.minutos * 60;
  if (!p.inicio) return null;
  return Math.max(0, ((p.fin ? ms(p.fin) : ahoraMs) - ms(p.inicio)) / 1000);
}

/** Tramo de horas de la parada del turno, para juntarla con la del ESP32. */
function tramoTurno(p: ParadaTurnoIot, ahoraMs: number): [number, number] | null {
  if (!p.inicio) return null;
  const a = ms(p.inicio);
  const b = p.fin ? ms(p.fin) : p.minutos != null ? a + p.minutos * 60_000 : ahoraMs;
  return [a, Math.max(a, b)];
}

const tramoEsp = (p: ParadaIot, ahoraMs: number): [number, number] => [ms(p.inicio), p.fin ? ms(p.fin) : ahoraMs];
const seCruzan = (x: [number, number], y: [number, number]) => x[0] < y[1] && y[0] < x[1];

/**
 * Agrega a la comparación las paradas de dispositivos que no están en servicio: se ven como lecturas de prueba, sin
 * variación ni totales. Lo que anotó el jefe deja de compararse cuando la línea no tiene ningún dispositivo en servicio.
 */
export function separarPruebas(oficial: { filas: FilaComparacion[]; totales: TotalTurno[] }, prueba: ParadaIot[], equipos: EquipoIot[], ahoraMs: number):
  { filas: FilaComparacion[]; totales: TotalTurno[] } {
  const linea = new Map(equipos.map((e) => [e.equipo_id, e.linea_id]));
  const filas: FilaComparacion[] = prueba.map((p) => ({
    clave: `prueba-${p.id}`, equipo_id: p.equipo_id, linea_id: linea.get(p.equipo_id) ?? '', inicio: p.inicio, fin: p.fin, esp32S: duracionParadaS(p, ahoraMs),
    reportadoS: null, variacionS: null, motivos: [], estado: { clave: 'prueba', texto: 'Lectura de prueba' }, resaltar: false, turno_id: null, con_falla: p.con_falla,
  }));
  return { filas: [...oficial.filas, ...filas], totales: oficial.totales };
}

/**
 * Compara las paradas del ESP32 con las que anotó el jefe en el turno: misma línea y horas que se cruzan; si el jefe
 * nombró la extrusora, solo con esa; si una anotación cubre dos paradas del ESP32, contra su suma. Las que no tienen
 * pareja quedan como «no reportada», «corta» (menos de 10 min) o «el ESP32 no la marcó».
 */
export function compararParadas(esp: ParadaIot[], turno: ParadaTurnoIot[], equipos: EquipoIot[], turnos: TurnoIot[], ahoraMs: number):
  { filas: FilaComparacion[]; totales: TotalTurno[] } {
  const filas: FilaComparacion[] = [];
  const usadas = new Set<string>();
  const turnoQueCubre = (lineaId: string, inicioMs: number) =>
    turnos.find((t) => t.linea_id === lineaId && ms(t.abierto_en) <= inicioMs && inicioMs < (t.cerrado_en ? ms(t.cerrado_en) : ahoraMs))?.id ?? null;

  for (const eq of equipos) {
    const propias = esp.filter((p) => p.equipo_id === eq.equipo_id);
    const candidatas = turno.filter((t) => {
      const tr = tramoTurno(t, ahoraMs);
      if (!tr || t.linea_id !== eq.linea_id) return false;
      if (t.equipo_id === eq.equipo_id) return true;
      return t.equipo_id == null && propias.some((p) => seCruzan(tramoEsp(p, ahoraMs), tr));
    });
    // Grupos por horas que se cruzan (unión de conjuntos); las anotaciones solo se juntan a través de una parada del ESP32.
    type Nodo = { tramo: [number, number]; esp?: ParadaIot; tur?: ParadaTurnoIot; padre: Nodo | null };
    const nodos: Nodo[] = [
      ...propias.map((p): Nodo => ({ tramo: tramoEsp(p, ahoraMs), esp: p, padre: null })),
      ...candidatas.map((t): Nodo => ({ tramo: tramoTurno(t, ahoraMs) ?? [0, 0], tur: t, padre: null })),
    ];
    const raiz = (x: Nodo): Nodo => (x.padre ? (x.padre = raiz(x.padre)) : x);
    nodos.forEach((x, i) => nodos.slice(i + 1).forEach((y) => {
      if ((x.esp || y.esp) && seCruzan(x.tramo, y.tramo) && raiz(x) !== raiz(y)) raiz(x).padre = raiz(y);
    }));
    const grupos = new Map<Nodo, Nodo[]>();
    for (const x of nodos) grupos.set(raiz(x), [...(grupos.get(raiz(x)) ?? []), x]);

    for (const grupo of grupos.values()) {
      const deEsp = grupo.flatMap((x) => (x.esp ? [x.esp] : []));
      if (!deEsp.length) continue; // solo anotaciones del turno: se ven abajo como «el ESP32 no la marcó»
      const delTurno = grupo.flatMap((x) => (x.tur ? [x.tur] : []));
      delTurno.forEach((t) => usadas.add(t.id));
      const esp32S = deEsp.reduce((s, p) => s + duracionParadaS(p, ahoraMs), 0);
      const abierta = deEsp.some((p) => !p.fin) || delTurno.some((t) => !t.fin && t.minutos == null);
      const inicioMs = Math.min(...grupo.map((x) => x.tramo[0]));
      const finMs = Math.max(...grupo.map((x) => x.tramo[1]));
      const reportadoS = delTurno.length ? delTurno.reduce((s, t) => s + (reportadoParadaS(t, ahoraMs) ?? 0), 0) : null;
      let estado: FilaComparacion['estado'];
      let variacionS: number | null;
      if (reportadoS != null) { estado = { clave: 'comparada', texto: 'Comparada' }; variacionS = reportadoS - esp32S; }
      else if (deEsp.some((p) => !p.fin)) { estado = { clave: 'en-curso', texto: 'En curso' }; variacionS = null; }
      else if (esp32S < PARADA_TURNO_MIN_S) { estado = { clave: 'corta', texto: 'Corta, no se anota en el turno' }; variacionS = null; }
      else { estado = { clave: 'no-reportada', texto: 'No reportada' }; variacionS = -esp32S; }
      filas.push({
        clave: deEsp.map((p) => p.id).join('+'),
        equipo_id: eq.equipo_id,
        linea_id: eq.linea_id,
        inicio: new Date(inicioMs).toISOString(),
        fin: abierta ? null : new Date(finMs).toISOString(),
        esp32S,
        reportadoS,
        variacionS,
        motivos: [...new Set(delTurno.map((t) => t.motivo ?? 'Sin motivo'))],
        estado,
        resaltar: variacionS != null && Math.abs(variacionS) >= VARIACION_ALERTA_S,
        turno_id: delTurno[0]?.turno_id ?? turnoQueCubre(eq.linea_id, inicioMs),
        con_falla: deEsp.some((p) => p.con_falla),
      });
    }
  }

  // Anotaciones del turno sin pareja en el ESP32 (solo de líneas y extrusoras que tienen ESP32).
  for (const t of turno) {
    if (usadas.has(t.id)) continue;
    const deLinea = equipos.filter((e) => e.linea_id === t.linea_id && (t.equipo_id == null || e.equipo_id === t.equipo_id));
    if (!deLinea.length) continue;
    const reportadoS = reportadoParadaS(t, ahoraMs);
    const desde = deLinea.map((e) => e.desde_datos).filter((d): d is string => !!d).map(ms);
    let estado: FilaComparacion['estado'];
    if (!t.inicio) estado = { clave: 'sin-hora', texto: 'Sin hora de inicio en el turno' };
    else if (!desde.length || ms(t.inicio) < Math.min(...desde)) estado = { clave: 'sin-datos', texto: 'El ESP32 aún no enviaba datos' };
    else estado = { clave: 'no-marcada', texto: 'El ESP32 no la marcó' };
    const variacionS = estado.clave === 'no-marcada' ? reportadoS : null;
    filas.push({
      clave: `turno-${t.id}`,
      equipo_id: t.equipo_id,
      linea_id: t.linea_id,
      inicio: t.inicio,
      fin: t.fin,
      esp32S: null,
      reportadoS,
      variacionS,
      motivos: [t.motivo ?? 'Sin motivo'],
      estado,
      resaltar: variacionS != null && Math.abs(variacionS) >= VARIACION_ALERTA_S,
      turno_id: t.turno_id,
      con_falla: false,
    });
  }

  filas.sort((a, b) => (b.inicio ? ms(b.inicio) : -Infinity) - (a.inicio ? ms(a.inicio) : -Infinity));
  return { filas, totales: totalesPorTurno(filas, turnos) };
}

/** Totales por turno: tiempo del ESP32, tiempo reportado y variación. */
export function totalesPorTurno(filas: FilaComparacion[], turnos: TurnoIot[]): TotalTurno[] {
  // Totales por turno: no cuentan las anotaciones sin hora ni las de antes de que el ESP32 mandara datos.
  const porTurno = new Map<string, TotalTurno>();
  for (const f of filas) {
    if (f.estado.clave === 'sin-datos' || f.estado.clave === 'sin-hora') continue;
    const k = f.turno_id ?? `fuera-${f.linea_id}`;
    const t = turnos.find((x) => x.id === f.turno_id);
    const tot = porTurno.get(k) ?? { turno_id: f.turno_id, nombre: t?.nombre ?? 'Fuera de turno', linea_id: f.linea_id, esp32S: 0, reportadoS: 0, variacionS: 0 };
    tot.esp32S += f.esp32S ?? 0;
    tot.reportadoS += f.reportadoS ?? 0;
    tot.variacionS += f.variacionS ?? 0;
    porTurno.set(k, tot);
  }
  const orden = (x: TotalTurno) => { const t = turnos.find((y) => y.id === x.turno_id); return t ? ms(t.abierto_en) : -Infinity; };
  return [...porTurno.values()].sort((a, b) => orden(b) - orden(a));
}

/** «+12 min», «−3 min 20 s», «0 min». */
export function variacionTexto(segundos: number): string {
  const s = Math.round(segundos);
  if (Math.abs(s) < 60 && s !== 0) return `${s > 0 ? '+' : '−'}${Math.abs(s)} s`;
  if (s === 0) return '0 min';
  return `${s > 0 ? '+' : '−'}${duracionParada(Math.abs(s))}`;
}

/** Sin datos del ESP32 por 2 minutos o más se muestra como «Sin señal del ESP32» (pedido de Ronald, 17-dic). */
export const HUECO_SENAL_S = 120;

/** Un minuto del resumen por minuto, con el horómetro que llegó en él. */
export interface MinutoIot {
  minuto: string;
  horometro_s_min: number | null;
  horometro_s_max: number | null;
}

/**
 * Tramo sin datos del ESP32. No es una parada: no se sabe si la extrusora paró. reinicio = el horómetro volvió atrás
 * (el ESP32 se reinició, por ejemplo por un corte de energía). fin = null: sigue sin señal.
 */
export interface CorteSenal {
  equipo_id: string;
  inicio: string;
  fin: string | null;
  reinicio: boolean;
}

/**
 * Tramos sin datos de 2 minutos o más entre minutos seguidos del resumen (ordenados por minuto), contando desde el
 * último minuto de antes de hoy, y el que sigue abierto si ya no llegan datos. Del más reciente al más antiguo.
 */
export function cortesDeSenal(equipoId: string, minutos: MinutoIot[], anterior: MinutoIot | null, ahoraMs: number): CorteSenal[] {
  const lista = anterior ? [anterior, ...minutos] : minutos;
  const cortes: CorteSenal[] = [];
  for (let i = 1; i < lista.length; i++) {
    const prev = lista[i - 1] as MinutoIot;
    const sig = lista[i] as MinutoIot;
    const finPrev = Date.parse(prev.minuto) + 60_000;
    if ((Date.parse(sig.minuto) - finPrev) / 1000 < HUECO_SENAL_S) continue;
    cortes.push({
      equipo_id: equipoId,
      inicio: new Date(finPrev).toISOString(),
      fin: new Date(Date.parse(sig.minuto)).toISOString(),
      reinicio: sig.horometro_s_min != null && prev.horometro_s_max != null && sig.horometro_s_min < prev.horometro_s_max,
    });
  }
  const ultimo = lista[lista.length - 1];
  if (ultimo) {
    const finUltimo = Date.parse(ultimo.minuto) + 60_000;
    if ((ahoraMs - finUltimo) / 1000 >= HUECO_SENAL_S) {
      cortes.push({ equipo_id: equipoId, inicio: new Date(finUltimo).toISOString(), fin: null, reinicio: false });
    }
  }
  return cortes.sort((a, b) => Date.parse(b.inicio) - Date.parse(a.inicio));
}

/** Segundos sin señal; si sigue, hasta «ahora». */
export function duracionCorteS(c: Pick<CorteSenal, 'inicio' | 'fin'>, ahoraMs: number): number {
  return Math.max(0, ((c.fin ? Date.parse(c.fin) : ahoraMs) - Date.parse(c.inicio)) / 1000);
}

/**
 * Tras un corte de señal no se sabe qué pasó en el hueco: el reloj «Desde» vuelve a contar desde el primer dato después
 * del corte, si el estado actual empezó antes. Devuelve el nuevo inicio o null si no cambia.
 */
export function desdeTrasCorte(estadoDesde: string | null, cortes: Pick<CorteSenal, 'fin'>[]): string | null {
  const finales = cortes.filter((c) => c.fin).map((c) => Date.parse(c.fin as string));
  if (!finales.length || !estadoDesde) return null;
  const ultimo = Math.max(...finales);
  return ultimo > Date.parse(estadoDesde) ? new Date(ultimo).toISOString() : null;
}
