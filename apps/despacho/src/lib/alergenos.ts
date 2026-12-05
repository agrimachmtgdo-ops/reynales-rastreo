/** T2b: alérgenos de producto y la limpieza de la línea al cambiar de uno a otro. */
export const ALERGENO_TEXTO: Record<string, string> = { ninguno: 'sin alérgeno', mani: 'maní', sesamo: 'sésamo' };

export interface PendienteAlergeno { alergeno: string; desde: string; desde_id: string; ultimo_en: string; lote: string | null }
export interface RetenidoAlergeno { limpieza_en: string; sacos: number; unidades: number; lote: string | null; jefe: string | null }
export interface LimpiezaTurno {
  pendiente: PendienteAlergeno | null;
  retenido: RetenidoAlergeno | null;
  sacos: number;
  pasos: { id: string; texto: string }[];
}

/** ¿Envasar este producto exige registrar antes la limpieza? Solo si su alérgeno es otro que el que dejó la línea. */
export function exigeLimpieza(pendiente: PendienteAlergeno | null | undefined, alergenoProducto: string | null | undefined): boolean {
  if (!pendiente) return false;
  return (alergenoProducto ?? 'ninguno') !== pendiente.alergeno;
}

export function leerLimpieza(d: unknown): LimpiezaTurno {
  const x = (d ?? {}) as Partial<LimpiezaTurno>;
  return { pendiente: x.pendiente ?? null, retenido: x.retenido ?? null, sacos: Number(x.sacos ?? 0), pasos: Array.isArray(x.pasos) ? x.pasos : [] };
}
