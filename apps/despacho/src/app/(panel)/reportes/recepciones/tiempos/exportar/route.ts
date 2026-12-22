import { descarga } from '@/lib/supabase/server';
import { datosExportacion, libroTiempos, respuestaXlsx } from '@/lib/recepcionesExportar';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel de Tiempos y control con los filtros de la pantalla. */
async function generar(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  return respuestaXlsx(libroTiempos(d), `tiempos-recepcion-${d.f.desde}-al-${d.f.hasta}.xlsx`);
}

export const GET = descarga(generar);
