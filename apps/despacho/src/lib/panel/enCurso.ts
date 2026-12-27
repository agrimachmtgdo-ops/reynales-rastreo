/**
 * Panel gerencial · harina que el turno abierto ya hizo y todavía nadie anotó (auditoría del 26/12). Los libros la reciben recién cuando el turno registra su llenado,
 * así que hasta entonces los silos parecen tener más lugar del que tienen. Es una estimación con el mismo ritmo del ERP: no es un saldo, no se guarda y no se suma a los libros.
 * Lo que el turno ya anotó se descuenta, para no contarlo dos veces.
 */
import { ventanaTurno } from '../maquina.ts';
import type { DatosHoy } from './hoy.ts';
import { minutosMarcha, pendienteDe } from './reglasInv.ts';

export interface EnCurso {
  turno: string; /** Hora de inicio del turno, en ISO. */ desde: string; /** Horas de reloj menos lo que estuvo parado. */ horas: number; paradas: number; ritmo: number;
  /** Lo que el turno ya anotó: está en los libros. */ anotado: number; /** Lo que falta anotar, estimado. */ kg: number; /** El turno sigue abierto después de su hora: el tiempo se corta ahí. */ fuera: boolean;
  /** Horas de cada máquina, cuando salen de su marcha declarada. */ equipos?: { horas: number; nominal: number }[]; /** Anotó más de lo que dan sus horas. */ sobra?: number;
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

/** Turno abierto sin horas de marcha: se dice cuál es y desde cuándo está abierto, pero no se estima nada. */
export interface SinMarcha { turno: string; abierto: string | null; motivo: string }
/**
 * Lo mismo, pero solo con la marcha que alguien declaró (01.03-A, R12 y R13). Que el turno esté programado o abierto no prueba que la línea haya corrido, y un horómetro en prueba tampoco:
 * sin horas la respuesta es «Sin base» y los supuestos quedan para el simulador.
 */
export function cursoDeMarcha(d: DatosHoy | null | undefined, linea_id: string | undefined, r: { ritmo: number | null; nominal: number | null }): { curso: EnCurso | null; sinBase: SinMarcha | null } {
  const t = d?.turnos?.filter((x) => x.linea_id === linea_id && x.estado === 'abierto' && !x.devuelto).sort((a, b) => (b.abierto_en ?? b.fecha).localeCompare(a.abierto_en ?? a.fecha))[0];
  if (!d || !linea_id || !t) return { curso: null, sinBase: null };
  const no = (motivo: string) => ({ curso: null, sinBase: { turno: t.turno, abierto: t.abierto_en, motivo } }), tramos = d.tramos?.get(t.id);
  if (d.tramos === null || !d.anotado || d.detenidas === null) return no('No se pudieron leer sus horas, sus paradas o lo que ya anotó');
  if (!tramos?.length) return no('Nadie anotó a qué hora arrancaron las máquinas');
  if (!r.ritmo || !r.nominal || tramos.some((x) => x.equipo && !x.nominal)) return no('Falta la capacidad de una máquina en el catálogo');
  const min = minutosMarcha(tramos, d.detenidas?.get(t.id) ?? [], d.ahora), equipos = [...min].map(([e, m]) => ({ horas: m / 60, nominal: tramos.find((x) => (x.equipo ?? '') === e)!.nominal ?? r.nominal! })), anotado = d.anotado.get(t.id) ?? 0, p = pendienteDe(equipos, r.ritmo / r.nominal, anotado);
  return { sinBase: null, curso: { turno: t.turno, desde: tramos.map((x) => x.desde).sort()[0]!, horas: Math.max(0, ...equipos.map((x) => x.horas)), paradas: d.paradas?.get(t.id)?.min ?? 0, ritmo: r.ritmo, anotado, kg: Math.round(p.pendiente), fuera: false, equipos, sobra: Math.round(p.sobra) } };
}
