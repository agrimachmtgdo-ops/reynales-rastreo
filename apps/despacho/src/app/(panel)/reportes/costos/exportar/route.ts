import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarCostos } from '@/lib/costosServidor';
import { hojasCostos } from '@/lib/costosExcel';
import { hoyBolivia, leerFiltros } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx } from '@/lib/xlsx';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

/** Reportes R6: costo del flete del período en Excel (resumen, por ruta, transportista, cliente y camión). */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) return new Response('Sin permiso.', { status: 403 });
  const filtros = leerFiltros(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const datos = await cargarCostos(filtros.desde, filtros.hasta);
  if (datos.error) return new Response(`No se pudo exportar: ${datos.error}`, { status: 500 });
  const titulo = [
    `${(await empresaPublica()).nombre_corto} · Costo del flete`,
    `Camiones que salieron del ${formatoFecha(filtros.desde)} al ${formatoFecha(filtros.hasta)} · en bolivianos (USD solo referencia, al tipo de cambio del día de cada viaje) · generado el ${formatoFecha(hoyBolivia())}`,
  ];
  return new Response(new Uint8Array(libroXlsx(hojasCostos(datos.camiones, titulo))), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="costo-flete-${filtros.desde}-a-${filtros.hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
