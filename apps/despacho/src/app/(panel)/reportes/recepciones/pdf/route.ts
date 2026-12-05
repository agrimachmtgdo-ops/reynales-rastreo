import { datosExportacion } from '@/lib/recepcionesExportar';
import { pdfResumenRecepciones, respuestaPdf } from '@/lib/pdf/RecepcionesPdf';
import { formatoHora } from '@/lib/tipos';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta del Resumen de recepciones, con los filtros de la pantalla, la fecha y quién lo generó. */
export async function GET(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  const pdf = await pdfResumenRecepciones({ titulo: 'Resumen de recepciones', filtros: d.filtros, autor: d.autor, emitido: formatoHora(new Date().toISOString()) }, d.filas, d.metas);
  return respuestaPdf(pdf, `recepciones-${d.f.desde}-al-${d.f.hasta}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}
