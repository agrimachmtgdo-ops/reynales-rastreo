import type { NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirArchivoErp } from '@/lib/archivoErp';

export const dynamic = 'force-dynamic';

/** Abre el respaldo de una regularización con un enlace firmado de 1 minuto. La base decide si el usuario puede verlo. */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string; reg: string }> }) {
  const { reg } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(reg)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('regularizaciones_pedido').select('archivo').eq('id', reg).maybeSingle();
  if (!data?.archivo) return new Response('Respaldo no disponible.', { status: 404 });
  return abrirArchivoErp(supabase, data.archivo);
}
