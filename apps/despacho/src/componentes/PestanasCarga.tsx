import { crearClienteServidor } from '@/lib/supabase/server';
import { misPermisos } from '@/lib/permisosServidor';
import { circuitosCarga } from '@/lib/circuitosCarga';
import { leerYoVl } from '@/lib/ventaLocal';
import EnlacesCarga from './EnlacesCarga';

/**
 * Almacenes › Preparación y carga: une los dos circuitos en una entrada, cada uno con su pantalla, permisos y funciones de
 * siempre. Quien usa uno solo no ve pestañas.
 */
export default async function PestanasCarga({ activa }: { activa: 'exportacion' | 'local' }) {
  const { data: permisos } = await misPermisos();
  let local = activa === 'local';
  if (!local && !permisos.modulosApagados.includes('erp')) {
    const { data, error } = await (await crearClienteServidor()).rpc('vl_yo');
    const yo = error ? null : leerYoVl(data);
    local = !!yo && (yo.carga || yo.ve || yo.porteria);
  }
  const c = circuitosCarga(permisos, local, activa);
  return c.length > 1 ? <EnlacesCarga circuitos={c} activa={activa} /> : null;
}
