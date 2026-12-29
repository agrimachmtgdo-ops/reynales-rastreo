import 'server-only';
import type { crearClienteServidor } from './supabase/server';
import type { AvisosCamion } from './porteria';

/** Avisos de Portería por camión para las pantallas de despacho. Null si no se pudieron leer: no significa «sin avisos». */
export async function leerAvisosCamion(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, ids: string[]): Promise<Map<string, AvisosCamion> | null> {
  const bloques: string[][] = [];
  for (let i = 0; i < ids.length; i += 200) bloques.push(ids.slice(i, i + 200));
  const partes = await Promise.all(bloques.map((b) => supabase.rpc('porteria_avisos', { p_ids: b })));
  if (partes.some((p) => p.error)) return null;
  return new Map(partes.flatMap((p) => (p.data ?? []) as AvisosCamion[]).map((a) => [a.asignacion_id, a]));
}
