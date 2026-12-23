import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { leerFiltrosResumen, textoFiltrosResumen } from '@/lib/resumenProductoLotes';
import { cargarResumenProducto } from '@/lib/resumenProductoLotesServidor';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { respuestaPdfKardex } from '@/lib/pdf/KardexPdf';
import { pdfResumenProducto } from '@/lib/pdf/ResumenProductoPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Resumen por producto en PDF carta apaisado, con el período, la fecha y quién lo generó. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltrosResumen(Object.fromEntries(sp.entries()), hoy);
  const supabase = await crearClienteServidor();
  const [{ resultado, comparado, error }, autor] = await Promise.all([cargarResumenProducto(supabase, f, hoy), nombreUsuario(supabase)]);
  if (error) return new Response(`No se pudo generar el PDF: ${error}`, { status: 500 });
  const pdf = await pdfResumenProducto({ filtros: textoFiltrosResumen(f), autor, emitido: formatoHora(new Date().toISOString()) }, resultado, f.vista === 'calibre', comparado,
    f.clase === 'terminado' ? 'producto terminado' : 'subproductos y mermas');
  return respuestaPdfKardex(pdf, `resumen-lotes-${f.clase}-${f.desde}-al-${f.hasta}.pdf`, sp.has('descargar'));
}

export const GET = descarga(generar);
