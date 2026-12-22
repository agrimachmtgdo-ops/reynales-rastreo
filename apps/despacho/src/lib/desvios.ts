import type { SupabaseClient } from '@supabase/supabase-js';

type Camion = { id: string; desvio_desde?: string | null; bloqueo_id?: string | null };
/** `falla` = la consulta no respondió: las filas traen el dato anterior (si lo hay), no «sin desvío» ni «sin bloqueo». */
type Resultado<T> = { filas: T[]; falla: boolean };

async function agregar<T extends Camion>(supabase: SupabaseClient, filas: T[], columna: 'desvio_desde' | 'bloqueo_id', previas: Camion[]): Promise<Resultado<T>> {
  const { data, error } = await supabase.from('asignaciones').select(`id, ${columna}`).not(columna, 'is', null);
  const origen = error || !data ? previas : (data as unknown as Camion[]);
  const valor = new Map(origen.map((x) => [x.id, x[columna] ?? null]));
  return { filas: filas.map((f) => ({ ...f, [columna]: valor.get(f.id) ?? null })), falla: Boolean(error || !data) };
}

/** Agrega a los camiones la hora desde la que están fuera del corredor de su ruta (alerta de desvío, ola 2 entrega 4). */
export const conDesvios = <T extends Camion>(supabase: SupabaseClient, filas: T[], previas: Camion[] = []) => agregar(supabase, filas, 'desvio_desde', previas);

/** Agrega el bloqueo de ruta en el que está detenido cada camión (Misiones M3c). */
export const conBloqueos = <T extends Camion>(supabase: SupabaseClient, filas: T[], previas: Camion[] = []) => agregar(supabase, filas, 'bloqueo_id', previas);
