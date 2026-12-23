import { NextResponse, type NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

/** Abre el respaldo de una regularización con un enlace firmado de 1 minuto. La base decide si el usuario puede verlo. */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string; reg: string }> }) {
  const { reg } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(reg)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('regularizaciones_pedido').select('archivo').eq('id', reg).maybeSingle();
  if (!data?.archivo) return new Response('Respaldo no disponible.', { status: 404 });
  const { data: firmado, error } = await supabase.storage.from('erp').createSignedUrl(data.archivo, 60);
  if (error || !firmado?.signedUrl) return new Response('El archivo no está disponible.', { status: 404 });
  const r = NextResponse.redirect(firmado.signedUrl, 302);
  r.headers.set('Cache-Control', 'no-store');
  r.headers.set('Referrer-Policy', 'no-referrer');
  return r;
}
