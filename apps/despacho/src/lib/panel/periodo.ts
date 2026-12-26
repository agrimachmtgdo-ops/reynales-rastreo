/**
 * Panel gerencial · período y comparación (America/La_Paz). Un período en curso se compara con el mismo tramo del anterior,
 * nunca con el anterior completo. Las dos fechas y los días que cuenta cada uno se escriben siempre.
 */
import { fechaBo } from '../fechas.ts';

export type ClavePeriodo = 'turno' | 'dia' | 'semana' | 'quincena' | 'mes' | 'anio' | 'rango';
export const PERIODOS: { id: ClavePeriodo; texto: string }[] = [
  { id: 'dia', texto: 'Día' }, { id: 'semana', texto: 'Semana' }, { id: 'quincena', texto: 'Quincena' }, { id: 'mes', texto: 'Mes' }, { id: 'anio', texto: 'Año' }, { id: 'rango', texto: 'Rango' },
];
/** Producción mira además un solo turno: el último del día de planta. No se compara con un período. */
export const PERIODOS_PRODUCCION: { id: ClavePeriodo; texto: string }[] = [{ id: 'turno', texto: 'Turno' }, ...PERIODOS];
export type ClaveComparacion = 'anterior' | 'anio' | 'no';
export const COMPARACIONES: { id: ClaveComparacion; texto: string }[] = [
  { id: 'anterior', texto: 'Tramo anterior' }, { id: 'anio', texto: 'Año anterior' }, { id: 'no', texto: 'Sin comparar' },
];
export interface Tramo { desde: string; hasta: string; dias: number }
export interface Periodo extends Tramo {
  clave: ClavePeriodo; comparar: ClaveComparacion;
  /** Último día natural del período; si es posterior a `hasta`, el período sigue en curso. */
  fin: string; diasTotales: number; enCurso: boolean;
  previo: Tramo | null;
}

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const DIA = 86_400_000;
const ms = (f: string) => Date.parse(`${f}T00:00:00Z`);
const iso = (t: number) => new Date(t).toISOString().slice(0, 10);
export const mover = (f: string, d: number) => iso(ms(f) + d * DIA);
export const diasEntre = (a: string, b: string) => Math.round((ms(b) - ms(a)) / DIA) + 1;
export const esFecha = (f: unknown): boolean => typeof f === 'string' && FECHA.test(f) && !Number.isNaN(ms(f)) && iso(ms(f)) === f;
const finMes = (f: string) => iso(Date.UTC(Number(f.slice(0, 4)), Number(f.slice(5, 7)), 0));
const inicioMesAnterior = (f: string) => iso(Date.UTC(Number(f.slice(0, 4)), Number(f.slice(5, 7)) - 2, 1));
/** La misma fecha del año anterior; el 29 de febrero pasa al 28. */
export function anioAntes(f: string): string {
  const x = `${Number(f.slice(0, 4)) - 1}${f.slice(4)}`;
  return esFecha(x) ? x : `${x.slice(0, 8)}28`;
}
/** Días que se piden de una vez como máximo. */
export const MAX_DIAS = 400;

const tramo = (desde: string, hasta: string): Tramo => ({ desde, hasta, dias: diasEntre(desde, hasta) });

export function leerPeriodo(p: { periodo?: string; desde?: string; hasta?: string; comparar?: string }, hoy: string, opciones = PERIODOS): Periodo {
  const clave: ClavePeriodo = opciones.some((x) => x.id === p.periodo) ? (p.periodo as ClavePeriodo) : 'mes';
  const comparar: ClaveComparacion = clave === 'turno' ? 'no' : COMPARACIONES.some((x) => x.id === p.comparar) ? (p.comparar as ClaveComparacion) : 'anterior';
  let desde = hoy, fin = hoy;
  const segunda = Number(hoy.slice(8)) > 15;
  if (clave === 'semana') { desde = mover(hoy, -((new Date(ms(hoy)).getUTCDay() + 6) % 7)); fin = mover(desde, 6); }
  if (clave === 'quincena') { desde = `${hoy.slice(0, 8)}${segunda ? '16' : '01'}`; fin = segunda ? finMes(hoy) : `${hoy.slice(0, 8)}15`; }
  if (clave === 'mes') { desde = `${hoy.slice(0, 8)}01`; fin = finMes(hoy); }
  if (clave === 'anio') { desde = `${hoy.slice(0, 4)}-01-01`; fin = `${hoy.slice(0, 4)}-12-31`; }
  if (clave === 'rango') {
    let a = esFecha(p.desde) ? p.desde! : mover(hoy, -6), b = esFecha(p.hasta) ? p.hasta! : hoy;
    if (a > b) [a, b] = [b, a];
    if (b > hoy) b = hoy;
    if (a > b) a = b;
    if (diasEntre(a, b) > MAX_DIAS) a = mover(b, 1 - MAX_DIAS);
    desde = a; fin = b;
  }
  const hasta = fin > hoy ? hoy : fin;
  const actual = tramo(desde, hasta);
  let previo: Tramo | null = null;
  if (comparar === 'anio') previo = tramo(anioAntes(desde), anioAntes(hasta));
  if (comparar === 'anterior') {
    if (clave === 'mes') { const a = inicioMesAnterior(desde), b = mover(a, actual.dias - 1), f = finMes(a); previo = tramo(a, b > f ? f : b); }
    else if (clave === 'quincena') {
      const a = segunda ? `${hoy.slice(0, 8)}01` : `${inicioMesAnterior(desde).slice(0, 8)}16`, b = mover(a, actual.dias - 1), f = segunda ? `${hoy.slice(0, 8)}15` : finMes(a);
      previo = tramo(a, b > f ? f : b);
    } else if (clave === 'anio') previo = tramo(anioAntes(desde), anioAntes(hasta));
    else if (clave === 'semana') previo = tramo(mover(desde, -7), mover(hasta, -7));
    else previo = tramo(mover(desde, -actual.dias), mover(desde, -1));
  }
  return { ...actual, clave, comparar, fin, diasTotales: diasEntre(desde, fin), enCurso: fin > hoy || hasta === hoy, previo };
}

export const textoTramo = (t: Pick<Tramo, 'desde' | 'hasta'>) => (t.desde === t.hasta ? fechaBo(t.desde) : `${fechaBo(t.desde)} al ${fechaBo(t.hasta)}`);
/** Qué se compara con qué, y cuántos días cuenta cada tramo. */
export function textoComparacion(p: Periodo): string {
  const curso = p.enCurso ? `En curso: ${p.dias} de ${p.diasTotales} ${p.diasTotales === 1 ? 'día' : 'días'}, hoy cuenta hasta esta hora. ` : '';
  if (!p.previo) return `${curso}Sin comparación.`;
  const distinto = p.previo.dias !== p.dias ? ` Los tramos no tienen los mismos días: ${p.dias} contra ${p.previo.dias}.` : '';
  return `${curso}Se compara con el ${textoTramo(p.previo)} (${p.previo.dias} ${p.previo.dias === 1 ? 'día' : 'días'}).${distinto}`;
}

/** Variación de un flujo. Sin registros en el tramo anterior no hay base; una base de cero tampoco permite un porcentaje. */
export function cambio(actual: number | null, previo: number | null, p: Periodo): string | undefined {
  if (!p.previo) return undefined;
  if (actual === null) return undefined;
  if (previo === null) return `Sin base comparable: no hay registros del ${textoTramo(p.previo)}`;
  if (previo === 0) return `Sin base: el tramo anterior fue cero`;
  const pct = ((actual - previo) / Math.abs(previo)) * 100;
  const r = Math.round(pct * 10) / 10;
  return `${r > 0 ? '▲ +' : r < 0 ? '▼ −' : 'Igual, '}${Math.abs(r).toLocaleString('es-BO')} % contra el tramo comparado`;
}

/** La comparación en pocas palabras, para una tarjeta. Un saldo es una foto: no se compara con un período. */
export function comparacionCorta(comparacion: string | undefined, p: Periodo, esSaldo: boolean): string {
  if (esSaldo) return 'Saldo de hoy, no se compara';
  if (!p.previo) return 'Sin comparar';
  if (!comparacion) return 'Sin comparación posible';
  if (comparacion.startsWith('No se pudo')) return comparacion;
  if (comparacion.startsWith('Sin base')) return 'Sin registros para comparar';
  return comparacion.replace('contra el tramo comparado', p.comparar === 'anio' ? 'contra el año anterior' : 'contra el tramo anterior');
}

/** Parámetros del período para los enlaces: al volver de un detalle se conservan. */
export function parametros(p: Periodo): Record<string, string> {
  return { periodo: p.clave, ...(p.clave === 'rango' ? { desde: p.desde, hasta: p.hasta } : {}), ...(p.comparar === 'anterior' ? {} : { comparar: p.comparar }) };
}

/** Varias funciones de planta aceptan hasta 93 días por consulta: estos tramos cubren el período entero, sin repetir ni saltar un día. */
const TRAMO = 90;
export function tramos(p: Pick<Periodo, 'desde' | 'hasta'>): { p_desde: string; p_hasta: string }[] {
  const partes: { p_desde: string; p_hasta: string }[] = [];
  for (let d = p.desde; d <= p.hasta; d = mover(d, TRAMO)) { const h = mover(d, TRAMO - 1); partes.push({ p_desde: d, p_hasta: h < p.hasta ? h : p.hasta }); }
  return partes;
}
