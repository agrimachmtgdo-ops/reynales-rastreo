/**
 * Panel gerencial · harina que el turno abierto ya hizo y todavía nadie anotó (auditoría del 26/12). Los libros la reciben recién cuando el turno registra su llenado,
 * así que hasta entonces los silos parecen tener más lugar del que tienen. Es una estimación con el mismo ritmo del ERP: no es un saldo, no se guarda y no se suma a los libros.
 * Lo que el turno ya anotó se descuenta, para no contarlo dos veces.
 */
import { ventanaTurno } from '../maquina.ts';
import type { DatosHoy } from './hoy.ts';

export interface EnCurso {
  turno: string; /** Hora de inicio del turno, en ISO. */ desde: string; /** Horas de reloj menos lo que estuvo parado. */ horas: number; paradas: number; ritmo: number;
  /** Lo que el turno ya anotó: está en los libros. */ anotado: number; /** Lo que falta anotar, estimado. */ kg: number; /** El turno sigue abierto después de su hora: el tiempo se corta ahí. */ fuera: boolean;
}
const HORA = 3_600_000;
/** null: no hay un turno abierto de la línea, no se sabe su horario o no se pudo leer lo que ya anotó. */
export function enCurso(d: DatosHoy | null | undefined, linea_id: string | undefined, ritmo: number | null): EnCurso | null {
  if (!d?.turnos || !d.anotado || !linea_id || !ritmo) return null;
  const t = d.turnos.filter((x) => x.linea_id === linea_id && x.estado === 'abierto' && !x.devuelto).sort((a, b) => (b.abierto_en ?? b.fecha).localeCompare(a.abierto_en ?? a.fecha))[0];
  if (!t?.inicio || !t.fin) return null;
  const { inicioMs, finMs } = ventanaTurno(t.fecha, t.inicio, t.fin), ahora = Date.parse(d.ahora), hasta = Math.min(ahora, finMs);
  if (!(hasta > inicioMs)) return null;
  const paradas = d.paradas?.get(t.id)?.min ?? 0, horas = Math.max(0, (hasta - inicioMs) / HORA - paradas / 60), anotado = d.anotado.get(t.id) ?? 0;
  return { turno: t.turno, desde: new Date(inicioMs).toISOString(), horas, paradas, ritmo, anotado, kg: Math.max(0, Math.round(horas * ritmo - anotado)), fuera: ahora > finMs };
}
