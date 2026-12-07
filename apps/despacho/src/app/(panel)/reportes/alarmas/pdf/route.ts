import { datosTiemposAlarmas } from '@/lib/alarmasExportar';
import { pdfTiemposAlarmas } from '@/lib/pdf/AlarmasPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta de Tiempo de respuesta por área. */
export async function GET(peticion: Request) {
  const d = await datosTiemposAlarmas(peticion.url);
  if (!d.ok) return d.respuesta;
  const pdf = await pdfTiemposAlarmas({ filtros: d.filtros, autor: d.autor, emitido: d.emitido }, d.t, d.previo, d.avisos);
  return respuestaPdf(pdf, `tiempo-respuesta-${d.f.desde}-al-${d.f.hasta}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}
