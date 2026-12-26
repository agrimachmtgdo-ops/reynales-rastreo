import type { Pendiente } from './trabajo.ts';

/** Turno con HIS-EXT por declarar (his_ext_por_declarar). */
export interface TurnoPorDeclarar {
  turno_id: string; fecha: string; linea: string; turno: string | null; estado: 'abierto' | 'cerrado'; responsable: string | null;
  cerrado_en: string | null; pendiente_kg: number; silo_his: string | null; silo_soya: string | null;
}
const kg = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const dia = (f: string) => f.split('-').reverse().join('/');

/** Solo un turno ya cerrado deja saldos provisionales: el abierto todavía no asentó su materia prima. */
export const cerradosPorDeclarar = (l: TurnoPorDeclarar[]) => l.filter((t) => t.estado === 'cerrado');
/** Silos cuyo saldo es provisional mientras falte declarar. */
export const silosProvisionales = (l: TurnoPorDeclarar[]) =>
  new Set(cerradosPorDeclarar(l).flatMap((t) => [...(t.silo_his?.split(', ') ?? []), ...(t.silo_soya ? [t.silo_soya] : [])]));

/** Con `hoy` (Panel gerencial), el de un día anterior figura fuera de plazo. Sin él, la bandeja de siempre: solo muestra su día. */
export function pendientesHisExt(l: TurnoPorDeclarar[], hoy?: string): Pendiente[] {
  return l.map((t) => ({
    clave: `his-ext-${t.turno_id}`, titulo: `Declarar HIS-EXT · ${t.linea} · ${dia(t.fecha)}`,
    detalle: `${t.turno ? `${t.turno} · ` : ''}${t.estado === 'abierto' ? 'turno en curso, ' : ''}hasta ${kg(Number(t.pendiente_kg))} por declarar`, modulo: 'Planta y Producción',
    responsable: t.responsable ?? 'Jefe de turno', porDesignar: false, plazo: t.fecha, vencido: !!hoy && t.fecha < hoy,
    prioridad: t.estado === 'cerrado' ? 'alta' : 'media', accion: 'Declarar', enlace: `/planta/${t.turno_id}`, mio: false,
  }));
}
/** Texto único del aviso: qué saldos no se deben tomar como existencia física. Null si no hay nada provisional. */
export function textoProvisional(l: TurnoPorDeclarar[]): { silos: string; hasta: string; turnos: number } | null {
  const c = cerradosPorDeclarar(l);
  if (!c.length) return null;
  return { silos: [...silosProvisionales(l)].join(' y '), hasta: kg(c.reduce((s, t) => s + Number(t.pendiente_kg), 0)), turnos: c.length };
}
