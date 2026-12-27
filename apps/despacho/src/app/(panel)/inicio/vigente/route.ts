import { accesoPanel, conteoACiegas } from '@/lib/panel/panelServidor';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** ¿Esta persona puede seguir viendo los saldos que tiene en pantalla? Responde sí o no, sin ningún dato. Una consulta congelada, una impresión o una página guardada por el navegador preguntan aquí antes de mostrarlos. */
export async function GET() {
  const no = (status: number) => new Response(null, { status, headers: { 'cache-control': 'no-store' } });
  try {
    const supabase = await crearClienteServidor(), { data: permisos } = await consultarPermisosYModulos(supabase), acceso = await accesoPanel(supabase, permisos);
    return no(acceso && !(await conteoACiegas(supabase, acceso.permisos)) ? 204 : 403);
  } catch { return no(503); }
}
