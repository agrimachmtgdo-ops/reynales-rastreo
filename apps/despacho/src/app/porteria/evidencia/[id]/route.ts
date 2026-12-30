import type { NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirArchivoErp } from '@/lib/archivoErp';

export const dynamic = 'force-dynamic';

/** Evidencia (?archivo=n) o documento de cierre de una salida sin autorización. La base decide quién lo ve. */
export async function GET(req: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const archivo = req.nextUrl.searchParams.get('archivo');
  if (!/^[0-9a-f-]{36}$/i.test(id) || (archivo !== null && !/^\d{1,15}$/.test(archivo))) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('salida_irregular_archivo', { p_salida: id, p_evento: archivo === null ? null : Number(archivo) });
  return abrirArchivoErp(supabase, typeof data === 'string' ? data : null);
}
