import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { ContadoRechazado } from './contadoImpago';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Ventas al contado con el cobro rechazado e impago. Vacía en una base sin 20280826000200: el aviso no aparece. */
export async function leerContadoRechazados(supabase: Cliente): Promise<ContadoRechazado[]> {
  const { data, error } = await supabase.rpc('contado_rechazados');
  return error ? [] : ((data ?? []) as ContadoRechazado[]);
}
