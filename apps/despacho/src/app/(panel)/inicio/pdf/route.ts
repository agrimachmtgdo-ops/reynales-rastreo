import { datosInforme } from '@/lib/panel/informeServidor';
import { pdfPanel } from '@/lib/pdf/PanelPdf';
import { respuestaPdf } from '@/lib/pdf/RecepcionesPdf';
import { descarga } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** PDF carta del panel gerencial, con las mismas cifras y el mismo período de la pantalla. */
async function generar(peticion: Request) {
  const d = await datosInforme(peticion.url);
  return d.ok ? respuestaPdf(await pdfPanel(d), `${d.archivo}.pdf`, new URL(peticion.url).searchParams.has('descargar')) : d.respuesta;
}

export const GET = descarga(generar);
