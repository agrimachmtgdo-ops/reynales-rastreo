/** Lo que devuelve turno_excepcion_ver: aprobación excepcional de un turno histórico sin horas. */
export interface ExcepcionTurno {
  susceptible: boolean; autoriza?: boolean; puede?: boolean;
  equipos?: { id: string; nombre: string }[]; controles?: { texto: string; ok: boolean; detalle?: string | null }[];
  lotes?: { codigo: string; producto: string; estado: string; saldo_kg: number }[]; excluye?: string[];
  excepcion?: { estado: 'aprobada' | 'revertida'; motivo: string; respaldo: string | null; archivo: string | null; autorizado_por: string; autorizado_en: string; revertido_por: string | null; revertido_en: string | null } | null;
}
export interface TurnoExcepcional {
  turno_id: string; fecha: string; turno: string | null; linea: string; estado_turno: string; produccion_kg: number; equipos: string | null;
  excepciones: { id: string; estado: string; motivo: string; respaldo: string | null; archivo: boolean; autorizado_por: string; autorizado_en: string; revertido_en: string | null; revertido_por: string | null }[];
}
