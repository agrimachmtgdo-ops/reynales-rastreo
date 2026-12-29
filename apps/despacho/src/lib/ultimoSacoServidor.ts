import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Últimos bultos ya declarados que siguen en planta, por lote (kg). null si la base todavía no los lleva: la pantalla no los ofrece. */
export async function leerUltimosSacos(supabase: Cliente): Promise<Record<string, number> | null> {
  const { data, error } = await supabase.from('lotes_ultimo_saco').select('lote_id, peso_bulto_kg').is('anulado_en', null).is('salida_mov_id', null).limit(1000);
  if (error) return null;
  return Object.fromEntries(((data ?? []) as { lote_id: string; peso_bulto_kg: number }[]).map((x) => [x.lote_id, Number(x.peso_bulto_kg)]));
}
