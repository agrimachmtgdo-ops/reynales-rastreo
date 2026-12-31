import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { calcularKardex, esParcial, leerFiltrosKardex, resumenPorLote } from '@/lib/kardexLotes';
import { cargarKardex, textoFiltrosKardex } from '@/lib/kardexLotesServidor';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { pdfKardex, respuestaPdfKardex } from '@/lib/pdf/KardexPdf';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Kardex de lotes en PDF carta apaisado, con los filtros de la pantalla, la fecha y quién lo generó. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const f = leerFiltrosKardex(Object.fromEntries(sp.entries()), hoyBolivia());
  const supabase = await crearClienteServidor();
  const [{ movs, opciones, error }, autor] = await Promise.all([cargarKardex(supabase, f), nombreUsuario(supabase)]);
  if (error) return new Response(`No se pudo generar el PDF: ${error}`, { status: 500 });
  const { filas, totales } = calcularKardex(movs, f);
  const pdf = await pdfKardex({ parcial: esParcial(f), filtros: textoFiltrosKardex(f, opciones), autor, emitido: formatoHora(new Date().toISOString()) }, filas, totales, resumenPorLote(movs, f));
  return respuestaPdfKardex(pdf, `kardex-lotes-${f.desde}-al-${f.hasta}.pdf`, sp.has('descargar'));
}

export const GET = descarga(generar);
