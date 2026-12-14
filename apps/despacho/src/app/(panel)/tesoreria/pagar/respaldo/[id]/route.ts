import { NextResponse, type NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

/** Tesorería · abre el respaldo de un documento por pagar con un enlace firmado de 1 minuto (solo quien lleva el libro). */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('cxp_documentos').select('respaldo_ruta').eq('id', id).maybeSingle();
  const ruta = (data as { respaldo_ruta: string | null } | null)?.respaldo_ruta;
  if (!ruta) return new Response('Respaldo no disponible.', { status: 404 });
  const { data: firmado, error } = await supabase.storage.from('tesoreria').createSignedUrl(ruta, 60);
  if (error || !firmado?.signedUrl) return new Response('El archivo no está disponible.', { status: 404 });
  const r = NextResponse.redirect(firmado.signedUrl, 302);
  r.headers.set('Cache-Control', 'no-store');
  r.headers.set('Referrer-Policy', 'no-referrer');
  return r;
}
