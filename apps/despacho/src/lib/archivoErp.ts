import 'server-only';
import { responderArchivo } from './enlaceArchivo';
import type { crearClienteServidor } from './supabase/server';

/** Abre un archivo privado del almacenamiento («erp» u otro) con un enlace firmado de 1 minuto. Si falta, lo dice. */
export async function abrirArchivoErp(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, ruta: string | null | undefined, deposito: 'erp' | 'cobranzas' | 'tesoreria' = 'erp'): Promise<Response> {
  if (!ruta) return new Response('Archivo no disponible.', { status: 404 });
  const { data } = await supabase.storage.from(deposito).createSignedUrl(ruta, 60);
  return responderArchivo(data?.signedUrl);
}
