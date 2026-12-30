import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { NO_HABILITADA, detalleError } from '@/lib/errores';
import type { ErrorBase } from '@/lib/errores';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
export interface Sector { id: string; nave: string; sector: string; activo: boolean }

const falta = (e: ErrorBase | null | undefined) => !!e && ['PGRST202', 'PGRST205', '42883', '42P01'].includes(e.code ?? '');
/** Texto del fallo de una lectura de Almacenes. Nunca se muestra una existencia en cero por un error. */
export const falloAlmacen = (que: string, e: ErrorBase) => (falta(e) ? NO_HABILITADA : `No se ${que}: ${detalleError(e)}`);

export async function leerSectores(supabase: Cliente): Promise<{ sectores: Sector[]; error: ErrorBase | null }> {
  const { data, error } = await supabase.from('alm_sectores').select('id, nave, sector, activo').order('nave').order('sector');
  return { sectores: (data ?? []) as Sector[], error: falta(error) ? null : error };
}
