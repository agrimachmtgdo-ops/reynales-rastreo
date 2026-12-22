import { descarga } from '@/lib/supabase/server';
import { datosDespachosExportar } from '@/lib/despachosExportar';
import { pdfDespachos } from '@/lib/pdf/DespachosPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta de Despachos de planta, con logo, filtros, fecha y hora de emisión y quién lo generó. */
async function generar(peticion: Request) {
  const d = await datosDespachosExportar(peticion.url);
  if (!d.ok) return d.respuesta;
  const pdf = await pdfDespachos(d);
  return respuestaPdf(pdf, `despachos-${d.f.desde}-al-${d.f.hasta}.pdf`, new URL(peticion.url).searchParams.has('descargar'));
}

export const GET = descarga(generar);
