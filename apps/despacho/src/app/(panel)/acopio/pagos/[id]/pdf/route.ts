import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, veCuentasAcopio } from '@/lib/perfiles';
import { empresaCompleta } from '@/lib/empresa';
import { leerPago } from '@/lib/acopioPagosServidor';
import { pdfComprobantePagoAcopio } from '@/lib/pdf/PagoAcopioPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Fase 1 · D · Comprobante de un pago o anticipo a un productor de maní en PDF. */
async function generar(peticion: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  if (!moduloActivo(permisos, 'acopio')) return new Response('El acopio no está activo en esta base.', { status: 404 });
  if (!veCuentasAcopio(permisos)) return new Response('Las cuentas de productores las ven tesorería, producción, gerencia y el administrador.', { status: 403 });
  const [d, empresa] = await Promise.all([leerPago(supabase, id), empresaCompleta(supabase)]);
  if (!d) return new Response('El comprobante no existe o no tiene acceso.', { status: 404 });
  const pdf = await pdfComprobantePagoAcopio(d, empresa);
  return respuestaPdf(pdf, `comprobante-pago-acopio-${d.pago.numero}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
