import 'server-only';
import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import { modulosApagadosDe, permisosDe, type Permisos } from '@/lib/perfiles';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Una base sin F2 no tiene fin_yo: nadie está restringido. La base decide igual qué datos entrega. */
const restringido = (r: { data: unknown; error: unknown }) => !r.error && (r.data as { restringido?: boolean } | null)?.restringido === true;

/**
 * Permisos combinados del usuario actual (todos sus perfiles). Devuelve { data } para
 * usarse dentro de Promise.all junto con otras consultas.
 */
export async function consultarPermisos(supabase?: ClienteServidor): Promise<{ data: Permisos }> {
  const cliente = supabase ?? (await crearClienteServidor());
  const { data } = await cliente.rpc('perfiles_actuales');
  const p = permisosDe(data);
  // F2: las plantas asignadas solo cambian lo que ven estos perfiles; los demás no pagan la consulta.
  if (p.esAdmin || !p.perfiles.some((x) => x === 'tesoreria' || x === 'comercial' || x === 'produccion')) return { data: p };
  const fin = await cliente.rpc('fin_yo');
  return { data: restringido(fin) ? permisosDe(data, [], null, true) : p };
}

/**
 * Igual que consultarPermisos, más el cargo del ERP y los módulos apagados de esta base (tabla configuracion_modulos),
 * para armar el menú y los avisos del panel. Si la tabla no se puede leer (por ejemplo, antes de
 * aplicar su migración), los módulos cuentan como prendidos, salvo el acopio, que cuenta como apagado
 * (modulosApagadosDe y MODULOS_CERRADOS).
 */
export async function consultarPermisosYModulos(supabase?: ClienteServidor): Promise<{ data: Permisos }> {
  const cliente = supabase ?? (await crearClienteServidor());
  const [{ data }, modulos, cargo, fin] = await Promise.all([
    cliente.rpc('perfiles_actuales'),
    cliente.from('configuracion_modulos').select('modulo, activo'),
    // Cargo del ERP Finanzas, para mostrar sus enlaces y pestañas (null si la base no tiene el ERP).
    cliente.rpc('erp_cargo'),
    // F2: plantas asignadas en Finanzas. Una base sin F2 no tiene la función: nadie está restringido.
    cliente.rpc('fin_yo'),
  ]);
  const cargoErp = !cargo.error && typeof cargo.data === 'string' && cargo.data ? cargo.data : null;
  const apagados = modulosApagadosDe(modulos.error ? null : modulos.data);
  // Base sin ERP (la función no existe): sus entradas no se muestran. Un corte o un permiso no la apagan.
  if (cargo.error?.code === 'PGRST202' && !apagados.includes('erp')) apagados.push('erp');
  return { data: permisosDe(data, apagados, cargoErp, restringido(fin)) };
}

/** Permisos y módulos del usuario, leídos una sola vez por página (los usan el aviso de acceso y los enlaces). */
export const misPermisos = cache(() => consultarPermisosYModulos());
