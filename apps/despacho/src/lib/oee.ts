/** T2c: OEE = disponibilidad × desempeño × calidad (lo calcula la base en oee_turnos). */
export interface Oee {
  turnos: number; en_curso: boolean; parada_abierta: boolean;
  real_min: number; planificada_min: number; no_planificada_min: number; externa_min: number; planificado_min: number; marcha_min: number;
  envasado_kg: number; no_conforme_kg: number; capacidad_kg_h: number | null; con_capacidad: boolean; posible_kg: number | null;
  disponibilidad_pct: number | null; desempeno_pct: number | null; calidad_pct: number | null; oee: number | null;
}

export const pctOee = (n: number | null | undefined) => (n == null ? '—' : `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`);

/** «465 min» → «7 h 45 min». */
export function duracionTexto(min: number | null | undefined): string {
  const m = Math.max(0, Math.round(Number(min ?? 0)));
  const h = Math.floor(m / 60), r = m % 60;
  return h ? (r ? `${h} h ${r} min` : `${h} h`) : `${r} min`;
}

/** Color del OEE: verde desde 85 %, oro desde 65 %, rojo debajo (referencias habituales de la industria). */
export const claseOee = (n: number | null | undefined) => (n == null ? '' : n >= 85 ? 'verde' : n >= 65 ? 'oro' : 'rojo');

/** Fila de paradas para la pantalla de registro (paradas_turno). */
export interface ParadaTurno {
  id: string; motivo: string | null; equipo: string | null; tipo: 'planificada' | 'no_planificada' | 'externa';
  inicio: string | null; fin: string | null; minutos: number | null; nota: string | null;
}

/** Hora actual de La Paz como «09:15» (para el campo de inicio). */
export function horaAhoraBolivia(d = new Date()): string {
  return new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false }).format(d);
}
