/**
 * Parte diario de planta (Control de producción · Fase 3b). Las cifras vienen de
 * balance_dia; el parte aprobado guarda una copia en partes_diarios.
 */
import type { Balance } from './balance';

export interface ParteDiario {
  fecha: string;
  estado: 'aprobado' | 'reabierto';
  novedades: string[];
  copia: { lineas: Balance[]; metas: Record<string, number | null>; turnos: number };
  aprobado_por: string | null;
  aprobado_en: string;
  historial: { reabierto_en: string; motivo: string }[];
  aprobador?: { nombre: string } | null;
}

export const SELECT_PARTE = '*, aprobador:usuarios!partes_diarios_aprobado_por_fkey(nombre)';

/** Minutos de un turno de planta (3 turnos de 8 horas). */
export const MINUTOS_TURNO = 480;

/** Disponibilidad: tiempo de los turnos menos las paradas, en %. */
export function disponibilidad(paradaMin: number, turnos: number): number | null {
  if (!turnos) return null;
  return Math.max(0, Math.round((1 - paradaMin / (turnos * MINUTOS_TURNO)) * 1000) / 10);
}

const CLAVES: (keyof Balance)[] = ['envasado_kg', 'transferido_kg', 'merma_kg', 'merma_estimada_kg', 'diferencia_kg'];

/** Líneas cuyas cifras cambiaron después de aprobar (por ejemplo, una anulación dentro de las 2 horas). */
export function cambiosDespues(copia: Balance[], actual: Balance[]): string[] {
  const nombres: string[] = [];
  for (const a of actual) {
    const c = copia.find((x) => x.linea_id === a.linea_id);
    const distinto = !c
      || Math.abs(Number(c.entradas.total_kg) - Number(a.entradas.total_kg)) > 0.5
      || CLAVES.some((k) => Math.abs(Number(c[k] ?? 0) - Number(a[k] ?? 0)) > 0.5);
    if (distinto) nombres.push(a.linea);
  }
  for (const c of copia) if (!actual.some((a) => a.linea_id === c.linea_id)) nombres.push(c.linea);
  return nombres;
}

/** % de la meta del plan cumplido. */
export const cumplimiento = (envasadoKg: number, metaKg: number | null | undefined) =>
  metaKg && metaKg > 0 ? Math.round((envasadoKg / metaKg) * 100) : null;

export const toneladasTexto = (kg: number) => `${(kg / 1000).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} t`;
