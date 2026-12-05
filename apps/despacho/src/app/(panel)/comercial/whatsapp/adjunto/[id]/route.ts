import { NextResponse } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';

/**
 * Abre un adjunto de WhatsApp: lee el mensaje con los permisos del usuario (solo si puede ver la
 * conversación) y redirige a un enlace temporal del almacenamiento privado, válido 60 segundos.
 */
export async function GET(_: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('wa_mensajes').select('media_ruta').eq('id', id).maybeSingle();
  const ruta = (data as { media_ruta: string | null } | null)?.media_ruta;
  if (!ruta) return new NextResponse('Adjunto no disponible.', { status: 404 });
  const { data: firmado } = await supabase.storage.from('whatsapp').createSignedUrl(ruta, 60);
  if (!firmado?.signedUrl) return new NextResponse('No se pudo abrir el adjunto.', { status: 404 });
  return NextResponse.redirect(firmado.signedUrl);
}
