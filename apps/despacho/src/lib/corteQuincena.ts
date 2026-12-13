/** Turnos · E4: corte quincenal de una línea con producción estimada (harina integral). */

export type RolSiloCorte = 'producto' | 'materia_prima' | 'his_ext' | 'insumo';

export interface SiloCorte {
  silo_id: string; codigo: string; nombre: string | null; producto: string | null; rol: RolSiloCorte;
  capacidad_kg: number | null; tabla: boolean; sistema_kg: number; inicio_kg: number | null;
  /** Solo en el corte registrado. */
  medido_kg?: number; altura_m?: number | null; vacio?: boolean; diferencia_kg?: number; diferencia_pct?: number | null;
  ajusta?: boolean; motivo?: string | null;
}

export interface PrevioCorte {
  inicio: string; corte_anterior: string | null; horas_extrusora: number; base_kg: number; estimado_kg: number;
  envasado_kg: number; factor_actual: number; silos: SiloCorte[];
}

export interface CorteRegistrado {
  id: string; desde: string; hasta: string; inicio: string; medido_en: string; horas_extrusora: number; base_kg: number;
  estimado_kg: number; envasado_kg: number; silos_inicio_kg: number; silos_fin_kg: number; real_kg: number;
  diferencia_kg: number; diferencia_pct: number | null; factor_actual: number; factor_propuesto: number | null;
  factor_fuera: number | null; factor_aprobado: number | null; silos: SiloCorte[]; estado: 'por_aprobar' | 'aprobado';
  nota: string | null; jefe: string | null; registrado_por_nombre: string | null; aprobado_por_nombre: string | null;
  aprobado_en: string | null; motivo_aprobacion: string | null; propio: boolean;
}

export interface FilaHistorial {
  id: string; desde: string; hasta: string; estado: 'por_aprobar' | 'aprobado'; estimado_kg: number; real_kg: number;
  diferencia_kg: number; diferencia_pct: number | null; factor_actual: number; factor_aprobado: number | null;
}

export interface VistaCorte {
  linea: { id: string; nombre: string; registro_produccion: string; factor: number };
  desde: string; hasta: string; atrasado: boolean; puede_registrar: boolean; pendiente_anterior: string | null;
  tolerancia_pct: number; previo: PrevioCorte | null; silos_hoy: SiloCorte[] | null; corte: CorteRegistrado | null;
  historial: FilaHistorial[];
}

export const ROL_SILO: Record<RolSiloCorte, string> = {
  producto: 'harina (silo de producto)',
  materia_prima: 'soya de la receta',
  his_ext: 'HIS-EXT',
  insumo: 'consumido en la quincena',
};

export const factorTexto = (n: number | null | undefined) =>
  n == null ? '—' : Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/** «1 al 15 de diciembre» / «16 al 31 de diciembre». */
export function textoQuincena(desde: string, hasta: string): string {
  const d = new Date(`${desde}T12:00:00Z`);
  const h = new Date(`${hasta}T12:00:00Z`);
  const mes = h.toLocaleDateString('es-BO', { month: 'long', timeZone: 'UTC' });
  return `${d.getUTCDate()} al ${h.getUTCDate()} de ${mes}`;
}
