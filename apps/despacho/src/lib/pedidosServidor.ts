import 'server-only';
import { cargarProductos } from '@/lib/productosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';

/**
 * Si el usuario puede cargar pedidos (administrador o comercial) y si solo puede hacerlo para
 * sus clientes (comercial sin perfil de administrador; la base de datos aplica la misma regla).
 */
export async function permisosPedidos() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: usuario }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getUser()]);
  return {
    usuarioId: usuario.user?.id ?? null,
    puedeCargar: permisos.cargaPedidos,
    soloClientesPropios: permisos.esComercial && !permisos.esAdmin,
    vePrecios: permisos.vePrecios,
  };
}

/**
 * Clientes y destinos para el formulario. Un comercial ve solo sus clientes y los que no tienen
 * comercial asignado (la base de datos aplica la misma regla al guardar).
 */
export async function opcionesPedido() {
  const supabase = await crearClienteServidor();
  const [{ soloClientesPropios, usuarioId }, { data: clientes }, { data: ubicaciones }] = await Promise.all([
    permisosPedidos(),
    supabase.from('clientes').select('id, razon_social, nit_ruc, comercial_id').order('razon_social'),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais').eq('activo', true).order('nombre'),
  ]);
  const productos = await cargarProductos(true);
  const todos = (clientes ?? []) as { id: string; razon_social: string; nit_ruc: string | null; comercial_id: string | null }[];
  const propios = soloClientesPropios ? todos.filter((c) => !c.comercial_id || c.comercial_id === usuarioId) : todos;
  return {
    clientes: propios.map(({ id, razon_social, nit_ruc }) => ({ id, razon_social, nit_ruc })),
    ubicaciones: (ubicaciones ?? []) as { id: string; nombre: string; ciudad: string | null; pais: string }[],
    productos,
  };
}

/** Nombre de cada comercial activo (la tabla de usuarios solo la lee el administrador). */
export async function nombresComerciales(): Promise<Map<string, string>> {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('comerciales');
  return new Map(((data ?? []) as { id: string; nombre: string }[]).map((c) => [c.id, c.nombre]));
}

/** O4 · «Nombre (ciudad) · país» de una ubicación por id, o null (se lee aparte para no depender de una relación nueva). */
export async function nombreUbicacion(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, id: string | null | undefined): Promise<string | null> {
  if (!id) return null;
  const { data } = await supabase.from('ubicaciones').select('nombre, ciudad, pais').eq('id', id).maybeSingle();
  const u = data as { nombre: string; ciudad: string | null; pais: string } | null;
  return u ? `${u.nombre}${u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''} · ${u.pais}` : null;
}
