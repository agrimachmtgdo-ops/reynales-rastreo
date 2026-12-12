import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarViajes } from '@/lib/costosServidor';
import { textoAjuste, textoTarifa } from '@/lib/costos';
import { porTonelada, textoEstado, totalViajes, totalesPorTransportista, type TotalViajes } from '@/lib/viajes';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda } from '@/lib/xlsx';
import { leerFiltrosViajes } from '../filtros';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const r2 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 100) / 100);
const fechaHora = (iso: string | null) =>
  iso ? new Intl.DateTimeFormat('es-BO', { dateStyle: 'short', timeStyle: 'short', timeZone: 'America/La_Paz' }).format(new Date(iso)) : null;
const filaTotal = (t: TotalViajes): Celda[] => [t.nombre, t.viajes, t.conCosto, r2(t.toneladas), r2(t.costoBs), r2(t.costoUsd), r2(t.porViajeBs), r2(t.porViajeUsd), r2(t.porTnBs), r2(t.porTnUsd)];

/** Reportes R7a: detalle de viajes con costo en Excel (por transportista y una fila por viaje). */
export async function GET(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) return new Response('Sin permiso.', { status: 403 });
  const f = leerFiltrosViajes(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const datos = await cargarViajes(f.desde, f.hasta, f.transportista, f.estado);
  if (datos.error) return new Response(`No se pudo exportar: ${datos.error}`, { status: 500 });
  const periodo = f.desde === f.hasta ? `Viajes del ${formatoFecha(f.desde)}` : `Viajes del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)}`;
  const titulo = [`${(await empresaPublica()).nombre_corto} · Viajes y costos`, `${periodo} (fecha de carga) · en bolivianos (USD solo referencia, al tipo de cambio del día de cada viaje) · generado el ${formatoFecha(hoyBolivia())}`];
  const encTotales = ['Transportista', 'Viajes', 'Con costo', 'Toneladas', 'Total Bs', 'Total $us', 'Por viaje Bs', 'Por viaje $us', 'Por TN Bs', 'Por TN $us'];
  const libro = libroXlsx([
    {
      nombre: 'Por transportista', titulo, encabezado: encTotales,
      filas: [...totalesPorTransportista(datos.viajes).map(filaTotal), filaTotal(totalViajes(datos.viajes))],
    },
    {
      nombre: 'Viajes', titulo,
      encabezado: ['Fecha de carga', 'Misión', 'Cliente', 'Origen', 'Destino', 'Tramo', 'Transportista', 'Placa', 'Chofer', 'Estado', 'Entrega',
        'Toneladas', 'Tarifa', 'Origen de la tarifa', 'Ajuste', 'Costo Bs', 'Costo $us', 'Por TN Bs', 'Por TN $us'],
      filas: datos.viajes.map((v) => [fechaHora(v.salida), v.mision_codigo, v.cliente, v.origen, v.destino, v.tramo, v.transportista, v.placa, v.chofer,
        textoEstado(v.etapa), fechaHora(v.entrega), r2(v.toneladas), v.tarifa === null ? 'Sin tarifa' : textoTarifa(v),
        v.origen_tarifa === 'directo' ? 'Camión' : v.origen_tarifa === 'solicitud' ? 'Solicitud' : null, textoAjuste(v),
        r2(v.costo_bs), r2(v.costo_usd), r2(porTonelada(v.costo_bs, v.toneladas)), r2(porTonelada(v.costo_usd, v.toneladas))]),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="viajes-${f.desde}${f.hasta !== f.desde ? `-a-${f.hasta}` : ''}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
