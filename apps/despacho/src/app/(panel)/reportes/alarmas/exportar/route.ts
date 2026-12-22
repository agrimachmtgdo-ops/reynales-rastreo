import { descarga } from '@/lib/supabase/server';
import { datosTiemposAlarmas, libroTiemposAlarmas } from '@/lib/alarmasExportar';
import { respuestaXlsx } from '@/lib/recepcionesExportar';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel de Tiempo de respuesta por área (Resumen + una fila por alarma). */
async function generar(peticion: Request) {
  const d = await datosTiemposAlarmas(peticion.url);
  if (!d.ok) return d.respuesta;
  return respuestaXlsx(libroTiemposAlarmas(d), `tiempo-respuesta-${d.f.desde}-al-${d.f.hasta}.xlsx`);
}

export const GET = descarga(generar);
