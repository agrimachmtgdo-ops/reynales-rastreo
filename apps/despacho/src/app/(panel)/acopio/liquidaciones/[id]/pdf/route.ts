import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, veLiquidacionAcopio } from '@/lib/perfiles';
import { empresaCompleta } from '@/lib/empresa';
import { leerLiquidacion } from '@/lib/acopioLiquidacionServidor';
import { pdfLiquidacionAcopio } from '@/lib/pdf/LiquidacionAcopioPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Fase 1 · C · Liquidación a un productor en PDF, con los datos de la empresa de esta base. */
async function generar(peticion: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  if (!moduloActivo(permisos, 'acopio')) return new Response('El acopio no está activo en esta base.', { status: 404 });
  // Los mismos perfiles que la base (acopio_ve_liquidacion()), que además filtra las filas.
  if (!veLiquidacionAcopio(permisos)) return new Response('Las liquidaciones las ven producción, gerencia y el administrador.', { status: 403 });
  const [l, empresa] = await Promise.all([leerLiquidacion(supabase, id), empresaCompleta(supabase)]);
  if (!l) return new Response('La liquidación no existe o no tiene acceso.', { status: 404 });
  const pdf = await pdfLiquidacionAcopio(l, empresa);
  return respuestaPdf(pdf, `liquidacion-acopio-${l.numero}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
