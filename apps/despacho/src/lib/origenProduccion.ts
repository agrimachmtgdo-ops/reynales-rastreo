/** Origen de las horas y de la producción de harina: medido, declarado, estimado; calculado o comprobado. */
export type CategoriaHoras = 'medida' | 'declarada' | 'estimada' | 'desconocida';
export interface HoraRechazada { equipo_id: string; nombre: string; horas: string | null; arranque: string | null; parada: string | null; motivo: string | null }
export interface OrigenTurno {
  aplica: boolean; calculada_kg?: number; exige_reloj?: boolean;
  horas?: { id: string; nombre: string; horas: number | null; arranque: string | null; parada: string | null; categoria: CategoriaHoras; motivo: string | null }[];
  silos?: { silo: string; kg: number; control: { tipo: 'cierre' | 'conteo'; fecha: string } | null; posterior?: { tipo: 'cierre' | 'conteo'; fecha: string } | null; falta?: string | null }[];
  rechazados?: { fecha: string; mensaje: string; horas: HoraRechazada[]; marcha_desde: string | null; jefe: string | null; usuario: string | null }[];
}
export interface PeriodoSilo { desde: string | null; hasta: string; control: 'cierre' | 'conteo'; fisico_kg: number; calculada_kg: number; comprobada_kg: number; diferencia_kg: number; falta?: string | null }
export interface SiloComprobado {
  silo_id: string; silo: string; capacidad_kg: number | null; saldo_kg: number; exceso_kg: number | null; ultimo_envasado: string | null;
  sin_comprobar: { desde: string | null; calculada_kg: number; envasada_kg: number };
  /** Entre los dos últimos controles físicos. Solo es «comprobado» con conteo inicial, conteo final y sacos pesados. */
  conciliado?: PeriodoSilo | null; comprobado: PeriodoSilo | null;
}

export const CATEGORIA_HORAS: Record<CategoriaHoras, { texto: string; clase: string; explica: string }> = {
  medida: { texto: 'Medidas', clase: 'verde', explica: 'Dispositivo puesto en servicio por Gerencia' },
  declarada: { texto: 'Declaradas', clase: '', explica: 'El jefe anotó arranque y parada' },
  estimada: { texto: 'Estimadas', clase: 'oro', explica: 'Sin arranque ni parada' },
  desconocida: { texto: 'Sin registro', clase: '', explica: 'Turno histórico sin horas' },
};

/** Horas entre arranque y parada (HH:MM), cruzando la medianoche. Nada si falta una o son iguales. */
export function horasEntre(arranque?: string | null, parada?: string | null): number | null {
  const min = (h?: string | null) => (h && /^([01]\d|2[0-3]):[0-5]\d$/.test(h) ? Number(h.slice(0, 2)) * 60 + Number(h.slice(3)) : null);
  const a = min(arranque), p = min(parada);
  if (a == null || p == null || a === p) return null;
  return Math.round((((p - a + 1440) % 1440) / 60) * 100) / 100;
}

/** Un conteo posterior prueba la existencia, no la producción: esta solo se comprueba con conteo inicial, final y sacos pesados. */
export function estadoComprobacion(silos: OrigenTurno['silos']): { texto: string; clase: string } {
  const total = silos?.length ?? 0;
  const con = (silos ?? []).filter((s) => s.control).length;
  if (!total) return { texto: 'Sin producción en silo', clase: '' };
  if (con === total) return { texto: 'Comprobada', clase: 'verde' };
  return { texto: con ? 'Comprobada en parte' : 'Estimada', clase: 'oro' };
}

/** Silos que en libros pasan su capacidad: el dato no puede ser físico. */
export const silosExcedidos = (filas: SiloComprobado[]) => filas.filter((f) => Number(f.exceso_kg ?? 0) > 0);
