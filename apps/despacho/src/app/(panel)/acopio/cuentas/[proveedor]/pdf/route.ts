import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo, veCuentasAcopio } from '@/lib/perfiles';
import { empresaCompleta } from '@/lib/empresa';
import { leerCuentaProductor } from '@/lib/acopioPagosServidor';
import { pdfEstadoCuentaAcopio } from '@/lib/pdf/PagoAcopioPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Fase 1 · D · Estado de cuenta de un productor de maní en PDF, con los datos de la empresa de esta base. */
async function generar(peticion: Request, { params }: { params: Promise<{ proveedor: string }> }) {
  const { proveedor } = await params;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  if (!moduloActivo(permisos, 'acopio')) return new Response('El acopio no está activo en esta base.', { status: 404 });
  // Los mismos perfiles que la base (acopio_ve_pagos()), que además filtra las filas.
  if (!veCuentasAcopio(permisos)) return new Response('Las cuentas de productores las ven tesorería, producción, gerencia y el administrador.', { status: 403 });
  const [{ datos }, empresa] = await Promise.all([leerCuentaProductor(supabase, proveedor), empresaCompleta(supabase)]);
  if (!datos) return new Response('El productor no existe o no tiene acceso.', { status: 404 });
  const pdf = await pdfEstadoCuentaAcopio(datos, empresa, new Date().toISOString());
  return respuestaPdf(pdf, `estado-cuenta-${datos.productor.codigo}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
