import { descarga } from '@/lib/supabase/server';
import { datosExportacion } from '@/lib/recepcionesExportar';
import { pdfCalidad, respuestaPdf } from '@/lib/pdf/RecepcionesPdf';
import { formatoHora } from '@/lib/tipos';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta de Calidad y castigos. */
async function generar(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  const pdf = await pdfCalidad({ titulo: 'Calidad y castigos', filtros: d.filtros, autor: d.autor, emitido: formatoHora(new Date().toISOString()) }, d.filas);
  return respuestaPdf(pdf, `calidad-recepcion-${d.f.desde}-al-${d.f.hasta}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
