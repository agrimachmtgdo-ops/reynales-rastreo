import { fechaHoraBo } from './fechas.ts';
import type { ExcepcionHis } from './hisExt.ts';
import type { Pendiente } from './trabajo.ts';

/** Turno con HIS-EXT por declarar (his_ext_por_declarar). */
export interface TurnoPorDeclarar {
  turno_id: string; fecha: string; linea: string; turno: string | null; estado: 'abierto' | 'cerrado'; responsable: string | null;
  cerrado_en: string | null; pendiente_kg: number; silo_his: string | null; /** Los silos que confirmó el turno, separados por coma. */ silo_soya: string | null; excepcion?: ExcepcionHis | null;
}
const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
const dia = (f: string) => f.split('-').reverse().join('/');

/** Solo un turno ya cerrado deja saldos provisionales: el abierto todavía no asentó su materia prima. */
export const cerradosPorDeclarar = (l: TurnoPorDeclarar[]) => l.filter((t) => t.estado === 'cerrado');
/** Silos cuyo saldo es provisional mientras falte declarar. */
export const silosProvisionales = (l: TurnoPorDeclarar[]) =>
  new Set(cerradosPorDeclarar(l).flatMap((t) => [...(t.silo_his?.split(', ') ?? []), ...(t.silo_soya?.split(', ') ?? [])]));

export type SituacionTurno = 'abierto' | 'por_declarar' | 'por_aprobar';
/** Un turno está en una sola situación: en curso, cerrado y sin declarar (no se puede aprobar) o cerrado y listo para aprobar. */
export const situacionTurno = (t: { id: string; estado: string }, porDeclarar: ReadonlySet<string>): SituacionTurno | null =>
  (t.estado === 'abierto' ? 'abierto' : t.estado !== 'cerrado' ? null : porDeclarar.has(t.id) ? 'por_declarar' : 'por_aprobar');
/** «1 abierto, 4 por declarar y 2 por aprobar». Nunca una sola suma. */
export function textoSituaciones(n: Record<SituacionTurno, number>): string {
  const p = [n.abierto && `${n.abierto} ${n.abierto === 1 ? 'abierto' : 'abiertos'}`, n.por_declarar && `${n.por_declarar} por declarar`, n.por_aprobar && `${n.por_aprobar} por aprobar`].filter(Boolean) as string[];
  return p.length > 1 ? `${p.slice(0, -1).join(', ')} y ${p.at(-1)}` : p[0] ?? 'Ninguno';
}

/** Con `hoy` (Panel gerencial), el de un día anterior figura fuera de plazo. Sin él, la bandeja de siempre: solo muestra su día. */
export function pendientesHisExt(l: TurnoPorDeclarar[], hoy?: string): Pendiente[] {
  return l.map((t) => ({
    clave: `his-ext-${t.turno_id}`, titulo: `Declarar HIS-EXT · ${t.linea} · ${dia(t.fecha)}`,
    detalle: `${t.turno ? `${t.turno} · ` : ''}${t.estado === 'abierto' ? 'turno en curso, ' : ''}hasta ${kg(Number(t.pendiente_kg))} por declarar${t.excepcion ? `. Entregado con excepción: se declara hasta el ${fechaHoraBo(t.excepcion.plazo)}` : ''}`, modulo: 'Planta y Producción',
    responsable: t.excepcion?.responsable ?? t.responsable ?? 'Jefe de turno', porDesignar: false, plazo: t.excepcion ? diaBo(t.excepcion.plazo) : t.fecha, vencido: t.excepcion ? !!hoy && t.excepcion.vencida : t.estado === 'cerrado' && !!hoy && t.fecha < hoy,
    prioridad: t.estado === 'cerrado' ? 'alta' : 'media', accion: 'Declarar', enlace: `/planta/${t.turno_id}`, mio: false,
  }));
}
/** Texto único del aviso: qué saldos no se deben tomar como existencia física. Null si no hay nada provisional. */
export function textoProvisional(l: TurnoPorDeclarar[]): { silos: string; hasta: string; turnos: number } | null {
  const c = cerradosPorDeclarar(l);
  if (!c.length) return null;
  return { silos: [...silosProvisionales(l)].join(' y '), hasta: kg(c.reduce((s, t) => s + Number(t.pendiente_kg), 0)), turnos: c.length };
}
