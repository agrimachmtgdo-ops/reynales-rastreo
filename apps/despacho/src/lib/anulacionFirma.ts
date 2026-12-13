import type { crearClienteServidor } from '@/lib/supabase/server';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Producción fase 3: con el control «Anular con la firma del jefe» encendido, los jefes activos que pueden
 * firmar una anulación. Apagado (o sin la migración de la fase 3), null: se anula como antes, sin PIN.
 */
export async function jefesParaAnular(supabase: Cliente): Promise<{ id: string; nombre: string }[] | null> {
  const { data: activo } = await supabase.rpc('control_activo', { p_clave: 'anulacion_con_firma' });
  if (activo !== true) return null;
  const { data } = await supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre');
  return (data ?? []) as { id: string; nombre: string }[];
}
