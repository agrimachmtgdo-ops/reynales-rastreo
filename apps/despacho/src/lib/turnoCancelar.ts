import { horaBolivia, horaConDia, vencimientoTurno, type EstadoLista, type TurnoPlanta } from './turnos.ts';

/** Lo que devuelve turno_cancelar_ver: quién lo abrió, si el usuario puede cancelar y qué lo impide (null si se puede). */
export interface CancelarVer {
  autorizado: boolean; impide: string | null; abierto_por: string | null; abierto_en: string;
  registros: { id: string; texto: string; usuario: string | null; en: string }[];
}

/** Una fila de turno_quien_registro. */
export interface QuienRegistro { evento_id: string; turno_id: string; tipo: string; anulado: boolean; usuario: string | null; registrado_en: string; fuera_de_horario: boolean }

/** Una fila de turnos_cancelados. */
export interface TurnoCancelado {
  id: string; fecha: string; linea_id: string; linea: string; turno: string | null; abierto_en: string; abierto_por: string | null;
  cancelado_en: string; cancelado_por: string | null; motivo: string;
}

/** ¿Se ofrece «Cancelar turno»? En un turno abierto siempre, para que la pantalla explique; en uno cerrado, solo si no tiene nada que lo impida. */
export const ofreceCancelar = (estado: TurnoPlanta['estado'], v: CancelarVer | null): v is CancelarVer =>
  !!v?.autorizado && (estado === 'abierto' || (estado === 'cerrado' && !v.impide));

/** «Envasado cargado por Ana, 16:45 a 16:47»; varios usuarios, separados por «y». Null si no hay envasados vigentes. */
export function quienEnvaso(filas: QuienRegistro[], fecha: string): { texto: string; fuera: boolean } | null {
  const e = filas.filter((x) => x.tipo === 'envasado' && !x.anulado).sort((a, b) => a.registrado_en.localeCompare(b.registrado_en));
  if (!e.length) return null;
  const nombres = [...new Set(e.map((x) => x.usuario ?? 'un usuario sin nombre'))];
  const quien = nombres.length > 1 ? `${nombres.slice(0, -1).join(', ')} y ${nombres[nombres.length - 1]}` : nombres[0]!;
  const desde = horaConDia(e[0]!.registrado_en, fecha);
  const hasta = horaConDia(e[e.length - 1]!.registrado_en, fecha);
  return { texto: `Envasado cargado por ${quien}, ${desde === hasta ? desde : `${desde} a ${hasta}`}`, fuera: e.some((x) => x.fuera_de_horario) };
}

/** Turno abierto que ya terminó y todavía admite registros: la hora en que terminó («11:00»); si no, null. */
export function terminoSinCerrar(t: Parameters<typeof vencimientoTurno>[0], estado: EstadoLista, ahora = Date.now()): string | null {
  if (estado !== 'vencido') return null;
  const v = vencimientoTurno(t, ahora);
  return v.estado !== 'vencido' && v.fin != null ? horaBolivia(new Date(v.fin).toISOString()) : null;
}
