import 'server-only';
import { NextResponse } from 'next/server';
import type { crearClienteServidor } from './supabase/server';

/** Abre un archivo privado del almacenamiento «erp» con un enlace firmado de 1 minuto. */
export async function abrirArchivoErp(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, ruta: string | null): Promise<Response> {
  if (!ruta) return new Response('Archivo no disponible.', { status: 404 });
  const { data, error } = await supabase.storage.from('erp').createSignedUrl(ruta, 60);
  if (error || !data?.signedUrl) return new Response('El archivo no está disponible.', { status: 404 });
  const r = NextResponse.redirect(data.signedUrl, 302);
  r.headers.set('Cache-Control', 'no-store');
  r.headers.set('Referrer-Policy', 'no-referrer');
  return r;
}
