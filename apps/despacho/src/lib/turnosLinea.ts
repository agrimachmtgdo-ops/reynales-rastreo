/**
 * Turnos propios por línea (migración 20270815000100_turnos_por_linea).
 * Cada línea tiene su juego de turnos; una línea sin turnos propios usa los generales (sin línea).
 * Funciones puras: las usan Catálogos → Planta → Turnos, la apertura del turno y la meta del turno.
 */

export interface PlantillaTurno {
  id: string; nombre: string; hora_inicio: string; hora_fin: string;
  /** Línea dueña del turno; vacío = turno general. */
  linea_id?: string | null; orden?: number | null; activo?: boolean | null;
}

const DIA_MIN = 24 * 60;
/** «19:00» o «19:00:00» → minutos desde la medianoche. */
export const minutosDe = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));

/** Duración en minutos. Un turno que pasa la medianoche termina al día siguiente (19:00 a 07:00 = 720). */
export function duracionMin(t: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'>): number {
  const ini = minutosDe(t.hora_inicio), fin = minutosDe(t.hora_fin);
  return fin > ini ? fin - ini : fin - ini + DIA_MIN;
}

/** ¿Termina al día siguiente? */
export const pasaMedianoche = (t: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'>) => minutosDe(t.hora_fin) <= minutosDe(t.hora_inicio);

/** «8 h», «12 h», «7 h 30 min». */
export function horasTexto(min: number): string {
  const h = Math.floor(min / 60), m = min % 60;
  return m ? (h ? `${h} h ${m} min` : `${m} min`) : `${h} h`;
}

/** «19:00 a 07:00 (día siguiente)». */
export function horarioTexto(t: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'>): string {
  return `${t.hora_inicio.slice(0, 5)} a ${t.hora_fin.slice(0, 5)}${pasaMedianoche(t) ? ' (día siguiente)' : ''}`;
}

const activa = (p: PlantillaTurno) => p.activo !== false;
const porOrden = (a: PlantillaTurno, b: PlantillaTurno) => (a.orden ?? 0) - (b.orden ?? 0) || a.hora_inicio.localeCompare(b.hora_inicio);

/** ¿La línea tiene turnos propios activos? */
export const tieneTurnosPropios = (plantillas: PlantillaTurno[], lineaId: string) => plantillas.some((p) => activa(p) && p.linea_id === lineaId);

/** Los turnos activos de la línea o, si no tiene, los generales. Igual que public.turnos_de_linea. */
export function turnosDeLinea<T extends PlantillaTurno>(plantillas: T[], lineaId: string): T[] {
  const propios = tieneTurnosPropios(plantillas, lineaId);
  return plantillas.filter((p) => activa(p) && (propios ? p.linea_id === lineaId : !p.linea_id)).sort(porOrden);
}

/** El turno que corresponde a esta hora (minutos desde la medianoche, hora de La Paz). Un turno que pasa la medianoche cuenta ambos lados. */
export function turnoDeAhora<T extends Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'>>(turnos: T[], ahoraMin: number): T | undefined {
  return turnos.find((t) => {
    const a = minutosDe(t.hora_inicio), b = minutosDe(t.hora_fin);
    return a < b ? ahoraMin >= a && ahoraMin < b : ahoraMin >= a || ahoraMin < b;
  });
}

/** Fecha del turno: un turno que pasa la medianoche, antes de su hora de fin, empezó ayer. */
export function fechaSugerida(turno: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'> | undefined, ahoraMin: number, hoy: string, ayer: string): string {
  return turno && pasaMedianoche(turno) && ahoraMin < minutosDe(turno.hora_fin) ? ayer : hoy;
}

/**
 * Meta del turno = plan del día × horas del turno ÷ horas de los turnos activos de la línea.
 * Con 3 turnos de 8 h, cada uno lleva 1/3; con 2 de 12 h, 1/2. Sin turnos (o sin horas) toma el plan entero.
 */
export function metaTurno(planDiaKg: number, turno: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'> | null | undefined,
                          turnosLinea: Pick<PlantillaTurno, 'hora_inicio' | 'hora_fin'>[]): { kg: number; turnoMin: number; totalMin: number } {
  const totalMin = turnosLinea.reduce((s, t) => s + duracionMin(t), 0);
  const turnoMin = turno ? duracionMin(turno) : totalMin;
  if (!(planDiaKg > 0) || totalMin <= 0 || turnoMin <= 0) return { kg: 0, turnoMin, totalMin };
  return { kg: (planDiaKg * Math.min(turnoMin, totalMin)) / totalMin, turnoMin, totalMin };
}

/** «Harina integral · Noche» si el turno es propio de una línea; «Noche - SG» si es general. */
export function nombreConLinea(p: Pick<PlantillaTurno, 'nombre' | 'linea_id'>, nombreLinea: (id: string) => string | undefined): string {
  const linea = p.linea_id ? nombreLinea(p.linea_id) : undefined;
  return linea ? `${linea} · ${p.nombre}` : p.nombre;
}

/**
 * Turnos agrupados por línea (en el orden de las líneas) y, al final, los generales.
 * Sirve para la tabla del catálogo y para las opciones del filtro «Turno».
 */
export function agruparPorLinea<T extends PlantillaTurno>(plantillas: T[], lineas: { id: string; nombre: string }[]):
  { lineaId: string | null; titulo: string; turnos: T[] }[] {
  const grupos = lineas.map((l) => ({ lineaId: l.id as string | null, titulo: l.nombre, turnos: plantillas.filter((p) => p.linea_id === l.id).sort(porOrden) }))
    .filter((g) => g.turnos.length > 0);
  // Turnos de una línea que ya no está en la lista (borrada o fuera del filtro): con los generales no, aparte.
  const conocidas = new Set(lineas.map((l) => l.id));
  const huerfanos = plantillas.filter((p) => p.linea_id && !conocidas.has(p.linea_id)).sort(porOrden);
  if (huerfanos.length) grupos.push({ lineaId: 'otra', titulo: 'Otras líneas', turnos: huerfanos });
  const generales = plantillas.filter((p) => !p.linea_id).sort(porOrden);
  if (generales.length) grupos.push({ lineaId: null, titulo: 'Todas las líneas (generales)', turnos: generales });
  return grupos;
}

/** «3 turnos · 24 h» (solo los activos). */
export function resumenHoras(turnos: PlantillaTurno[]): string {
  const act = turnos.filter(activa);
  return `${act.length} turno${act.length === 1 ? '' : 's'} · ${horasTexto(act.reduce((s, t) => s + duracionMin(t), 0))}`;
}
