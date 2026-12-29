import type { NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirArchivoErp } from '@/lib/archivoErp';

export const dynamic = 'force-dynamic';

/** F2 · Abre el comprobante de un documento con un enlace firmado de 1 minuto. La base decide si el usuario puede verlo. */
export async function GET(peticion: NextRequest) {
  const tipo = peticion.nextUrl.searchParams.get('tipo') ?? '';
  const id = peticion.nextUrl.searchParams.get('id') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('fin_rastro', { p_tipo: tipo, p_id: id });
  const ruta = (data as { archivo: string | null } | null)?.archivo;
  if (!ruta) return new Response('Comprobante no disponible.', { status: 404 });
  return abrirArchivoErp(supabase, ruta);
}
