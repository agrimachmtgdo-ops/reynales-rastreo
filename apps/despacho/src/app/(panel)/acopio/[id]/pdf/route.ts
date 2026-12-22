import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, veAcopio } from '@/lib/perfiles';
import { empresaCompleta } from '@/lib/empresa';
import { leerBoleta, leerCalidadBoleta } from '@/lib/acopioServidor';
import { resumenCalidad } from '@/lib/acopioCalidad';
import { pdfBoletaAcopio } from '@/lib/pdf/BoletaAcopioPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Fase 1 · A · Boleta de acopio en PDF (media carta), con los datos de la empresa de esta base (y, Parte B, su calidad). */
async function generar(peticion: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  if (!moduloActivo(permisos, 'acopio')) return new Response('El acopio no está activo en esta base.', { status: 404 });
  // Los mismos perfiles que las páginas del acopio (contextoAcopio); la base además filtra las filas (ve_acopio()).
  if (!veAcopio(permisos)) return new Response('El acopio lo usan almacén, producción, gerencia y el administrador.', { status: 403 });
  const [b, empresa] = await Promise.all([leerBoleta(supabase, id), empresaCompleta(supabase)]);
  if (!b) return new Response('La boleta no existe o no tiene acceso.', { status: 404 });
  // Fase 1 · B · Con la muestra de calidad de la boleta, si la tiene (sin la Parte B en la base, no hay nada que leer).
  const muestra = (await leerCalidadBoleta(supabase, b.id)).find((a) => a.microlote_id === null);
  const pdf = await pdfBoletaAcopio({ ...b, calidad: muestra ? resumenCalidad(muestra) : null }, empresa);
  return respuestaPdf(pdf, `boleta-acopio-${b.numero}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
