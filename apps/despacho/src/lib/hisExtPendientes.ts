import { fechaHoraBo } from './fechas.ts';
import type { ExcepcionHis } from './hisExt.ts';
import type { Pendiente } from './trabajo.ts';

/** Turno con HIS-EXT por declarar (his_ext_por_declarar). */
export interface TurnoPorDeclarar {
  turno_id: string; fecha: string; linea: string; turno: string | null; estado: 'abierto' | 'cerrado'; responsable: string | null;
  cerrado_en: string | null; pendiente_kg: number; /** Con el control encendido: nadie dijo si se usó, aunque el saldo sea cero. */ sin_declarar?: boolean; silo_his: string | null; /** Los silos que confirmó el turno, separados por coma. */ silo_soya: string | null; excepcion?: ExcepcionHis | null;
}
const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
const dia = (f: string) => f.split('-').reverse().join('/');

/** Solo un turno ya cerrado deja saldos provisionales: el abierto todavía no asentó su materia prima. */
export const cerradosPorDeclarar = (l: TurnoPorDeclarar[]) => l.filter((t) => t.estado === 'cerrado');
/** Silos cuyo saldo es provisional mientras falte declarar. */
export const silosProvisionales = (l: TurnoPorDeclarar[]) =>
  new Set(cerradosPorDeclarar(l).filter((t) => Number(t.pendiente_kg) > 0).flatMap((t) => [...(t.silo_his?.split(', ') ?? []), ...(t.silo_soya?.split(', ') ?? [])]));

export type SituacionTurno = 'abierto' | 'por_declarar' | 'por_aprobar';
/** Un turno está en una sola situación: en curso, cerrado y sin declarar (no se puede aprobar) o cerrado y listo para aprobar. */
export const situacionTurno = (t: { id: string; estado: string }, porDeclarar: ReadonlySet<string>): SituacionTurno | null =>
  (t.estado === 'abierto' ? 'abierto' : t.estado !== 'cerrado' ? null : porDeclarar.has(t.id) ? 'por_declarar' : 'por_aprobar');
/** «1 abierto, 4 por declarar y 2 por aprobar». Nunca una sola suma. */
export function textoSituaciones(n: Record<SituacionTurno, number>): string {
  const p = [n.abierto && `${n.abierto} ${n.abierto === 1 ? 'abierto' : 'abiertos'}`, n.por_declarar && `${n.por_declarar} por declarar`, n.por_aprobar && `${n.por_aprobar} por aprobar`].filter(Boolean) as string[];
  return p.length > 1 ? `${p.slice(0, -1).join(', ')} y ${p.at(-1)}` : p[0] ?? 'Ninguno';
}

/** Solo una excepción que alguien autorizó da un plazo; pedida o rechazada no cambia nada. */
const conPlazo = (t: TurnoPorDeclarar) => !!t.excepcion?.autoriza && t.excepcion.estado !== 'rechazada';
/** Con saldo cero no hay kilos que mostrar: lo que falta es la respuesta. */
export const textoFalta = (t: Pick<TurnoPorDeclarar, 'pendiente_kg'>) => (Number(t.pendiente_kg) > 0 ? `hasta ${kg(Number(t.pendiente_kg))} por declarar` : 'falta decir si se usó');
/** Con `hoy` (Panel gerencial), el de un día anterior figura fuera de plazo. Sin él, la bandeja de siempre: solo muestra su día. */
export function pendientesHisExt(l: TurnoPorDeclarar[], hoy?: string): Pendiente[] {
  return l.map((t) => ({
    clave: `his-ext-${t.turno_id}`, titulo: `Declarar HIS-EXT · ${t.linea} · ${dia(t.fecha)}`,
    detalle: `${t.turno ? `${t.turno} · ` : ''}${t.estado === 'abierto' ? 'turno en curso, ' : ''}${textoFalta(t)}${conPlazo(t) ? `. Entregado con excepción: se declara hasta el ${fechaHoraBo(t.excepcion!.plazo)}` : ''}`, modulo: 'Planta y Producción',
    responsable: (conPlazo(t) ? t.excepcion!.responsable : t.responsable) ?? 'Jefe de turno', porDesignar: false, plazo: conPlazo(t) ? diaBo(t.excepcion!.plazo) : t.fecha, vencido: conPlazo(t) ? !!hoy && t.excepcion!.vencida : t.estado === 'cerrado' && !!hoy && t.fecha < hoy,
    prioridad: t.estado === 'cerrado' ? 'alta' : 'media', accion: 'Declarar', enlace: `/planta/${t.turno_id}`, mio: false,
  }));
}
/** Texto único del aviso: qué saldos no se deben tomar como existencia física. Null si no hay nada provisional. */
export function textoProvisional(l: TurnoPorDeclarar[]): { silos: string; hasta: string; turnos: number } | null {
  const c = cerradosPorDeclarar(l).filter((t) => Number(t.pendiente_kg) > 0);
  if (!c.length) return null;
  return { silos: [...silosProvisionales(c)].join(' y '), hasta: kg(c.reduce((s, t) => s + Number(t.pendiente_kg), 0)), turnos: c.length };
}
