import type { NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirArchivoErp } from '@/lib/archivoErp';
import type { ExcepcionCalidad } from '@/lib/calidadSalidas';

export const dynamic = 'force-dynamic';

/** Respaldo de una excepción de Calidad. La base decide quién la ve. */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('calidad_excepciones_lista').eq('id', id);
  return abrirArchivoErp(supabase, ((data ?? []) as ExcepcionCalidad[])[0]?.evidencia ?? null);
}
