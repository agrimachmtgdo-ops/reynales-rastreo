import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { modulosApagadosDe, permisosDe, type Permisos } from '@/lib/perfiles';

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

/**
 * Igual que consultarPermisos, más los módulos apagados de esta base (tabla configuracion_modulos),
 * para armar el menú y los avisos del panel. Si la tabla no se puede leer (por ejemplo, antes de
 * aplicar su migración), los módulos cuentan como prendidos, salvo el acopio, que cuenta como apagado
 * (modulosApagadosDe y MODULOS_CERRADOS).
 */
export async function consultarPermisosYModulos(supabase?: ClienteServidor): Promise<{ data: Permisos }> {
  const cliente = supabase ?? (await crearClienteServidor());
  const [{ data }, modulos] = await Promise.all([
    cliente.rpc('perfiles_actuales'),
    cliente.from('configuracion_modulos').select('modulo, activo'),
  ]);
  return { data: permisosDe(data, modulosApagadosDe(modulos.error ? null : modulos.data)) };
}
