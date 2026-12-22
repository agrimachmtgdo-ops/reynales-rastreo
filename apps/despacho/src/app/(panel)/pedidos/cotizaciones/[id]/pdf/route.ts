import { NextResponse, type NextRequest } from 'next/server';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { asegurarProformaPdf } from '@/lib/pdf/proformaServidor';
import { nombreArchivoProforma } from '@/lib/proformaArchivo';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/**
 * W4a · «Descargar PDF» de la proforma: abre la copia fija guardada al emitir (enlace firmado de 1 minuto).
 * Si todavía no existe (cotizaciones emitidas antes de W4a o un fallo al emitir) la genera y la guarda.
 * Quien ve el precio pero no puede guardar (gerencia) recibe el PDF directamente, sin copia.
 */
async function generar(req: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const r = await asegurarProformaPdf(id);
  if (!r.ok) {
    if (r.pdf) {
      return new Response(new Uint8Array(r.pdf), {
        headers: {
          'Content-Type': 'application/pdf',
          'Content-Disposition': `${req.nextUrl.searchParams.has('descargar') ? 'attachment' : 'inline'}; filename="${r.nombre ?? 'Proforma.pdf'}"`,
          'Cache-Control': 'no-store',
        },
      });
    }
    return new Response(r.mensaje, { status: 404, headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
  }
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('documentos_comerciales').select('ruta').eq('id', r.documento).maybeSingle();
  const ruta = (data as { ruta: string } | null)?.ruta;
  if (!ruta) return new Response('Documento no disponible.', { status: 404 });
  const descargar = req.nextUrl.searchParams.has('descargar');
  const { data: c } = await supabase.from('cotizaciones').select('numero, anio, version').eq('id', id).maybeSingle();
  const nombre = c ? nombreArchivoProforma(c as { numero: number | null; anio: number | null; version: number }) : 'Proforma.pdf';
  const { data: firmado, error } = await supabase.storage.from('comercial')
    .createSignedUrl(ruta, 60, descargar ? { download: nombre } : undefined);
  if (error || !firmado?.signedUrl) return new Response('El archivo no está disponible.', { status: 404 });
  const res = NextResponse.redirect(firmado.signedUrl, 302);
  res.headers.set('Cache-Control', 'no-store');
  res.headers.set('Referrer-Policy', 'no-referrer');
  return res;
}

export const GET = descarga(generar);
