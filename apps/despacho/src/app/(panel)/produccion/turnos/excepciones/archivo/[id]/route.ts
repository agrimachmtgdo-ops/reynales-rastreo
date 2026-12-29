import type { NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { abrirArchivoErp } from '@/lib/archivoErp';
import type { ExcepcionTurno } from '@/lib/excepcionTurno';

export const dynamic = 'force-dynamic';

/** Respaldo de una aprobación excepcional, con un enlace firmado de 1 minuto. La base decide quién puede verlo. */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.rpc('turno_excepcion_ver', { p_turno: id });
  const ruta = (data as ExcepcionTurno | null)?.excepcion?.archivo;
  if (!ruta) return new Response('Respaldo no disponible.', { status: 404 });
  return abrirArchivoErp(supabase, ruta);
}
