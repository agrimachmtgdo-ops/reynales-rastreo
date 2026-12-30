import { horaLaPaz } from './turnoPlanta.ts';

/** Arranque y parada de cada extrusora, declarados a mano por Producción en el turno. Todavía no hay horómetros. */
export interface RegistroExtrusora { accion: 'arranque' | 'parada' | 'sin_trabajo'; ocurrido_en: string | null; motivo: string | null; registrado_en: string; por: string | null }
export interface ExtrusoraTurno { id: string; nombre: string; arranque: string | null; parada: string | null; sin_trabajo: string | null; rojo_fenol: boolean; registros: RegistroExtrusora[] }
export interface MarchaTurno { obligatorio: boolean; equipos: ExtrusoraTurno[] }

export const NOMBRE_ACCION: Record<RegistroExtrusora['accion'], string> = { arranque: 'Arranque', parada: 'Parada final', sin_trabajo: 'No trabajó' };

/** Estado de una extrusora y el único paso que sigue. */
export function pasoExtrusora(e: Pick<ExtrusoraTurno, 'arranque' | 'parada' | 'sin_trabajo'>): { texto: string; tono: 'pendiente' | 'alerta' | 'ok' | 'gris'; sigue: 'arranque' | 'parada' | null } {
  if (e.sin_trabajo) return { texto: 'No trabajó', tono: 'gris', sigue: null };
  if (!e.arranque) return { texto: 'Falta el arranque', tono: 'alerta', sigue: 'arranque' };
  if (!e.parada) return { texto: `En marcha desde las ${horaLaPaz(e.arranque)}`, tono: 'ok', sigue: 'parada' };
  return { texto: `De ${horaLaPaz(e.arranque)} a ${horaLaPaz(e.parada)}`, tono: 'gris', sigue: null };
}

/** Lo declarado en el turno, propuesto en el cierre. Las horas efectivas las confirma siempre el jefe; «No trabajó» son 0. */
export function marchaParaCierre(m: MarchaTurno | null, equipo: string): { arranque: string; parada: string } | { horas: number } | null {
  const e = m?.equipos.find((x) => x.id === equipo);
  if (!e) return null;
  if (e.sin_trabajo) return { horas: 0 };
  return e.arranque ? { arranque: horaLaPaz(e.arranque), parada: e.parada ? horaLaPaz(e.parada) : '' } : null;
}
