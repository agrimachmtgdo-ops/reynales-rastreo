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
