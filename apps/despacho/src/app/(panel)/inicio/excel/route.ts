import { hojas } from '@/lib/panel/informe';
import { datosInforme } from '@/lib/panel/informeServidor';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel del panel gerencial, con las mismas cifras y el mismo período de la pantalla. */
async function generar(peticion: Request) {
  const d = await datosInforme(peticion.url);
  return d.ok ? respuestaXlsx(libroXlsx(hojas(d.capitulos, d.cabecera)), `${d.archivo}.xlsx`) : d.respuesta;
}

export const GET = descarga(generar);
