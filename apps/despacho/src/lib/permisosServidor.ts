import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { permisosDe, type Permisos } from '@/lib/perfiles';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Permisos combinados del usuario actual (todos sus perfiles). Devuelve { data } para
 * usarse dentro de Promise.all junto con otras consultas.
 */
export async function consultarPermisos(supabase?: ClienteServidor): Promise<{ data: Permisos }> {
  const cliente = supabase ?? (await crearClienteServidor());
  const { data } = await cliente.rpc('perfiles_actuales');
  return { data: permisosDe(data) };
}
