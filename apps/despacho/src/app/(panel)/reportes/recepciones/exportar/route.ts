import { datosExportacion, libroResumen, respuestaXlsx } from '@/lib/recepcionesExportar';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Excel del Resumen de recepciones (hojas Resumen y Detalle) con los filtros de la pantalla. */
export async function GET(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  return respuestaXlsx(libroResumen(d), `recepciones-${d.f.desde}-al-${d.f.hasta}.xlsx`);
}
