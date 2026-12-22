import { descarga } from '@/lib/supabase/server';
import { datosExportacion, libroProveedores, respuestaXlsx } from '@/lib/recepcionesExportar';
import { baseProveedores } from '@/lib/recepcionesReportes';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel de Proveedores (ranking y detalle) con los filtros de la pantalla. */
async function generar(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  return respuestaXlsx(libroProveedores(d, baseProveedores(d.filas, d.f, d.opciones.productos)), `proveedores-recepcion-${d.f.desde}-al-${d.f.hasta}.xlsx`);
}

export const GET = descarga(generar);
