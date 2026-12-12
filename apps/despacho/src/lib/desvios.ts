import type { SupabaseClient } from '@supabase/supabase-js';

/**
 * Agrega a los camiones la hora desde la que están fuera del corredor de su ruta
 * (alerta de desvío, ola 2 entrega 4). Si la base todavía no tiene la migración,
 * devuelve las filas sin cambios.
 */
export async function conDesvios<T extends { id: string; desvio_desde?: string | null }>(supabase: SupabaseClient, filas: T[]): Promise<T[]> {
  if (filas.length === 0) return filas;
  const { data, error } = await supabase.from('asignaciones').select('id, desvio_desde').not('desvio_desde', 'is', null);
  if (error || !data) return filas;
  const desde = new Map((data as { id: string; desvio_desde: string }[]).map((x) => [x.id, x.desvio_desde]));
  return filas.map((f) => ({ ...f, desvio_desde: desde.get(f.id) ?? null }));
}

/**
 * Agrega el bloqueo de ruta en el que está detenido cada camión (Misiones M3c). Consulta aparte
 * para que el tablero siga funcionando si la migración de bloqueos todavía no está aplicada.
 */
export async function conBloqueos<T extends { id: string; bloqueo_id?: string | null }>(supabase: SupabaseClient, filas: T[]): Promise<T[]> {
  if (filas.length === 0) return filas;
  const { data, error } = await supabase.from('asignaciones').select('id, bloqueo_id').not('bloqueo_id', 'is', null);
  if (error || !data) return filas;
  const bloqueo = new Map((data as { id: string; bloqueo_id: string }[]).map((x) => [x.id, x.bloqueo_id]));
  return filas.map((f) => ({ ...f, bloqueo_id: bloqueo.get(f.id) ?? null }));
}
