import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { fechaHoraBo } from '@/lib/fechas';
import { hoyBolivia } from '@/lib/reportes';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { empresaPublica } from '@/lib/empresa';
import { pdfTablas } from '@/lib/pdf/TablaPdf';
import { COLUMNAS_K, MODOS_KARDEX, armarKardex, filasK, leerPeticionK, notasK, type DatosKardex } from '@/lib/kardexV22';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';
const texto = (t: string, status: number) => new Response(t, { status, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });

/** Kardex de un producto en Excel o PDF, con el mismo período, alcance y cálculo de la pantalla. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams, q = leerPeticionK(Object.fromEntries(sp.entries()), hoyBolivia());
  if (!q.producto) return texto('Elija el producto.', 400);
  const s = await crearClienteServidor(), [{ data, error }, autor] = await Promise.all([s.rpc('alm_kardex', { p_producto: q.producto, p_desde: q.desde, p_hasta: q.hasta }), nombreUsuario(s)]), d = data as DatosKardex | null;
  if (error || !d) return texto('No se pudo leer el Kardex. Vuelva a intentarlo.', 500);
  const k = armarKardex(d, q.f), emitido = fechaHoraBo(new Date().toISOString()), lineas = notasK(d, q, k), filas = filasK(k);
  const nombre = `kardex-${d.producto.normalize('NFD').replace(/[^A-Za-z0-9]+/g, '-').toLowerCase()}-${MODOS_KARDEX[q.f.modo].replace(' ', '-').toLowerCase()}-${q.desde}-al-${q.hasta}`;
  if (sp.get('formato') === 'excel') {
    const libro = libroXlsx([{ nombre: 'Kardex', titulo: [`${(await empresaPublica()).nombre_corto} · Kardex de almacén`, ...lineas, `Emitido ${emitido} por ${autor}`], encabezado: COLUMNAS_K, anchos: [18, 36, 20, 28, 14, 14, 14, 20, 26, 70], filas }]);
    return new Response(new Uint8Array(libro), { headers: { 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'Content-Disposition': `attachment; filename="${nombre}.xlsx"`, 'Cache-Control': 'no-store' } });
  }
  const anchos = [70, 104, 66, 70, 50, 50, 54, 66, 70], pdf = await pdfTablas({ titulo: 'Kardex de almacén', subtitulo: 'Almacenes de Yacuiba · cifras en kg', lineas, autor, emitido,
    tablas: [{ columnas: COLUMNAS_K.map((t, i) => ({ t, w: anchos[i], der: i > 3 && i < 7 })), filas: filas.map((celdas, i) => ({ celdas, fuerte: i === 0 || i === filas.length - 1 })) }] });
  return new Response(new Uint8Array(pdf), { headers: { 'Content-Type': 'application/pdf', 'Content-Disposition': `inline; filename="${nombre}.pdf"`, 'Cache-Control': 'no-store' } });
}
export const GET = descarga(generar);
