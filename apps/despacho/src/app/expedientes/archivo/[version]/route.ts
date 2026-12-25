import { NextResponse, type NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';
import { DEPOSITO_GD } from '@/lib/gd/archivo';
import { seVe } from '@/lib/gd/textos';

export const dynamic = 'force-dynamic';
const respuesta = (texto: string, estado: number) => new NextResponse(texto, { status: estado, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });

/** Un HEAD (navegador o antivirus que revisa el enlace) no cuenta como apertura. */
export function HEAD() {
  return new NextResponse(null, { status: 200, headers: { 'Cache-Control': 'no-store' } });
}
/** Abre una versión: la base comprueba el permiso, deja constancia de quién la abrió, y se redirige a un enlace firmado de 60 s. */
export async function GET(request: NextRequest, { params }: { params: Promise<{ version: string }> }) {
  const { version } = await params;
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(version)) return respuesta('Archivo no válido.', 400);
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('gd_version_abrir', { p_version: version });
  const v = data as { permitido: boolean; ruta: string; mime: string; nombre: string | null } | null;
  if (error || !v?.permitido) return respuesta('El archivo no existe o no le corresponde.', 403);
  const descargar = request.nextUrl.searchParams.get('descargar') === '1' || !seVe(v.mime);
  const { data: firmado, error: e } = await supabase.storage.from(DEPOSITO_GD).createSignedUrl(v.ruta, 60, descargar ? { download: v.nombre || true } : undefined);
  if (e || !firmado?.signedUrl) return respuesta('El archivo no está disponible. Avise al administrador.', 404);
  return NextResponse.redirect(firmado.signedUrl, { status: 302, headers: { 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' } });
}
