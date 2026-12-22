import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { empresaPublica } from '@/lib/empresa';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { permisosAcopio, reportesPermitidos } from '@/lib/acopioPermisos';
import { leerFiltrosAcopio, mensajeErrorReporte } from '@/lib/acopioReportes';
import { csvDeHoja, hojasReporte, nombreArchivo, textoFiltrosAcopio } from '@/lib/acopioReportesHojas';
import { leerOpcionesReportes, leerReporteCompleto, nombreEmisor } from '@/lib/acopioReportesServidor';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/**
 * Fase 1 · E · Excel (?formato=xlsx, todas las hojas del reporte) o CSV (?formato=csv, el detalle) de un reporte del
 * acopio, con los mismos filtros de la pantalla. Solo el reporte que el perfil puede ver (la base igual se niega). Lee
 * el resumen y el detalle completo una vez cada uno; con más filas que el tope, pide acotar el período.
 */
async function generar(peticion: Request) {
  const url = new URL(peticion.url);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisosYModulos(supabase);
  const permitidos = reportesPermitidos(permisosAcopio(permisos));
  if (permitidos.length === 0) return new Response('Sin acceso a los reportes del acopio.', { status: 403 });
  const pedido = url.searchParams.get('reporte');
  if (pedido && !permitidos.includes(pedido as never)) return new Response('Este reporte del acopio no está entre los que usted ve.', { status: 403 });
  const hoy = hoyBolivia();
  const f = leerFiltrosAcopio(Object.fromEntries(url.searchParams), hoy, permitidos);
  const [{ datos, error }, { opciones }, emisor, empresa] = await Promise.all([
    leerReporteCompleto(supabase, f), leerOpcionesReportes(supabase), nombreEmisor(supabase), empresaPublica(),
  ]);
  if (!datos) {
    // Sin el mensaje crudo de la base: el tope de filas y el permiso con su texto; lo demás, genérico (el detalle, al log).
    if (error && error.code !== '42501' && error.code !== '54000') console.error('Exportar reporte del acopio:', error.code, error.message);
    return new Response(`No se pudo exportar. ${mensajeErrorReporte(error ?? {})}`,
      { status: error?.code === '42501' ? 403 : error?.code === '54000' ? 413 : 500, headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
  }
  const filtros = textoFiltrosAcopio(f, {
    productor: opciones.productores.find((p) => p.id === f.productor)?.nombre ?? null,
    calibre: opciones.calibres.find((c) => c.id === f.calibre)?.codigo ?? null,
  });
  const { hojas, csv } = hojasReporte(datos, f, { empresa: empresa.nombre_corto, filtros, emitido: `Emitido ${formatoHora(new Date().toISOString())} por ${emisor}` });
  const nombre = nombreArchivo(f, hoy);
  if (url.searchParams.get('formato') === 'csv') {
    return new Response(csvDeHoja(csv), {
      headers: { 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': `attachment; filename="${nombre}.csv"`, 'Cache-Control': 'no-store' },
    });
  }
  return respuestaXlsx(libroXlsx(hojas), `${nombre}.xlsx`);
}

export const GET = descarga(generar);
