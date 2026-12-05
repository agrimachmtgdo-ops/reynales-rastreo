import { NextResponse, type NextRequest } from 'next/server';
import { crearClienteServidor } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

/** P3/P4 · Abre el comprobante de un pago o un anticipo de estiba con un enlace firmado de 1 minuto (solo quien ve costos). */
export async function GET(_: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('No encontrado.', { status: 404 });
  const supabase = await crearClienteServidor();
  // El id es de un pago (P3) o de un anticipo (P4).
  const { data } = await supabase.from('pagos_estiba').select('comprobante').eq('id', id).maybeSingle();
  let ruta = (data as { comprobante: string | null } | null)?.comprobante;
  if (!data) {
    const { data: ant } = await supabase.from('anticipos_estiba').select('comprobante').eq('id', id).maybeSingle();
    ruta = (ant as { comprobante: string | null } | null)?.comprobante;
  }
  if (!ruta) return new Response('Comprobante no disponible.', { status: 404 });
  const { data: firmado, error } = await supabase.storage.from('estiba').createSignedUrl(ruta, 60);
  if (error || !firmado?.signedUrl) return new Response('El archivo no está disponible.', { status: 404 });
  const r = NextResponse.redirect(firmado.signedUrl, 302);
  r.headers.set('Cache-Control', 'no-store');
  r.headers.set('Referrer-Policy', 'no-referrer');
  return r;
}
