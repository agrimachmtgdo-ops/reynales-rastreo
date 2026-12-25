/** Capacidad medida de los silos. Cuentas puras: la base guarda los ensayos y calcula los volúmenes. */
export type Ensayo = {
  id: string; silo_id: string; ensayado_en: string; responsable: string; volumen_geometrico_m3: number; volumen_util_m3: number; altura_util_m: number; densidad_kg_m3: number; humedad_pct: number | null;
  altura_referencia_m: number | null; peso_referencia_kg: number | null; evidencia: string; nota: string | null; anulado_en: string | null; motivo_anulacion: string | null;
};

/** Kilos que cabrían con la densidad de ese ensayo. Con otra densidad, el mismo silo guarda otros kilos. */
export const kilosEnsayo = (e: Pick<Ensayo, 'volumen_util_m3' | 'densidad_kg_m3'>) => Math.round(Number(e.volumen_util_m3) * Number(e.densidad_kg_m3));

export const ENSAYOS_MINIMOS = 3;

/** Mediana de los ensayos vigentes: un ensayo malo no la mueve. Con menos de tres, es solo una referencia. */
export function resumenEnsayos(ensayos: Ensayo[]) {
  const k = ensayos.filter((e) => !e.anulado_en).map(kilosEnsayo).sort((a, b) => a - b);
  if (!k.length) return null;
  const m = Math.floor(k.length / 2);
  return { cantidad: k.length, kg: k.length % 2 ? k[m]! : Math.round((k[m - 1]! + k[m]!) / 2), minimo: k[0]!, maximo: k[k.length - 1]!, suficiente: k.length >= ENSAYOS_MINIMOS };
}

/** Número escrito a la boliviana: «3,25» o «3.25» → 3.25. Vacío → null; mal escrito → NaN. */
export function leerMedida(t: string | null): number | null {
  if (!t?.trim()) return null;
  return /^\d+([.,]\d+)?$/.test(t.trim()) ? Number(t.trim().replace(',', '.')) : NaN;
}
