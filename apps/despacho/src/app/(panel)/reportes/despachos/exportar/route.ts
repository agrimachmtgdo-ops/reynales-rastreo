import { descarga } from '@/lib/supabase/server';
import { datosDespachosExportar, libroDespachos } from '@/lib/despachosExportar';
import { respuestaXlsx } from '@/lib/recepcionesExportar';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel de Despachos de planta (hojas Resumen y Detalle) con los filtros de la pantalla. */
async function generar(peticion: Request) {
  const d = await datosDespachosExportar(peticion.url);
  if (!d.ok) return d.respuesta;
  return respuestaXlsx(libroDespachos(d), `despachos-${d.f.desde}-al-${d.f.hasta}.xlsx`);
}

export const GET = descarga(generar);
