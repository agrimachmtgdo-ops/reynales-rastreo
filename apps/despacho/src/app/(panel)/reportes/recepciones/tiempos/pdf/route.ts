import { descarga } from '@/lib/supabase/server';
import { datosExportacion } from '@/lib/recepcionesExportar';
import { pdfTiempos, respuestaPdf } from '@/lib/pdf/RecepcionesPdf';
import { formatoHora } from '@/lib/tipos';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta de Tiempos y control. */
async function generar(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  const pdf = await pdfTiempos({ titulo: 'Tiempos y control', filtros: d.filtros, autor: d.autor, emitido: formatoHora(new Date().toISOString()) }, d.filas, d.metas);
  return respuestaPdf(pdf, `tiempos-recepcion-${d.f.desde}-al-${d.f.hasta}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
