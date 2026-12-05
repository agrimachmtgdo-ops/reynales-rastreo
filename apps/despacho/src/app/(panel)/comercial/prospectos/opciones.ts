import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Productos terminados y lugares activos para los campos del prospecto. */
export async function opcionesProspecto(supabase: Cliente) {
  const [{ data: prods }, { data: ubic }] = await Promise.all([
    supabase.from('productos').select('id, nombre').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais').eq('activo', true).order('nombre'),
  ]);
  return {
    productos: (prods ?? []) as { id: string; nombre: string }[],
    lugares: ((ubic ?? []) as { id: string; nombre: string; ciudad: string | null; pais: string | null }[])
      .map((u) => ({ id: u.id, nombre: `${u.nombre}${u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''}${u.pais ? ` · ${u.pais}` : ''}` })),
  };
}
