import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { armarResumen } from '@/lib/evaluacionResumen';
import { INDICADORES, TEXTO_ESTADO, type Tramo } from '@/lib/evaluacion';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda, type Hoja } from '@/lib/xlsx';
import { leerFiltrosEvaluacion } from '../filtros';

export const dynamic = 'force-dynamic';

const r1 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 10) / 10);
const r2 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 100) / 100);
const pct = (n: number | null | undefined) => (n === null || n === undefined ? null : Math.round(n * 1000) / 10);

/** Reportes R7b: evaluación de transportistas en Excel (servicio por tramo y, con permiso, costos). */
export async function GET(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (permisos.soloClientesPropios) return new Response('Sin permiso.', { status: 403 });
  const f = leerFiltrosEvaluacion(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const r = await armarResumen(f.desde, f.hasta, permisos.veCostos);
  if (r.error) return new Response(`No se pudo exportar: ${r.error}`, { status: 500 });
  const filas = f.transportista ? r.filas.filter((x) => x.transportista_id === f.transportista) : r.filas;
  const periodo = f.desde === f.hasta ? formatoFecha(f.desde) : `${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)}`;
  const titulo = ['Industrias Reynales · Evaluación de transportistas', `Período ${periodo} · generado el ${formatoFecha(hoyBolivia())}`];

  const hojas: Hoja[] = ([1, 2] as Tramo[]).map((tramo) => {
    const ind = INDICADORES.filter((i) => i.peso[tramo] > 0);
    return {
      nombre: `Servicio tramo ${tramo}`, titulo,
      encabezado: ['Puesto', 'Transportista', 'Viajes', 'Puntaje', 'Puntaje anterior', 'Estado', ...ind.map((i) => `${i.nombre} (%)`), 'Ausencias', 'Rechazos', 'Entregas con novedad', 'Riesgo', 'Acción sugerida'],
      filas: filas.filter((x) => x.tramo === tramo).map((x): Celda[] => [
        x.puesto, x.transportista, x.viajes, r1(x.puntaje), r1(x.anterior), TEXTO_ESTADO[x.estado],
        ...ind.map((d) => pct(x.indicadores.find((i) => i.id === d.id)?.valor)),
        x.ausencias, x.rechazos, x.entregasConNovedad, x.riesgos.map((y) => y.texto).join(' · ') || null, x.accion,
      ]),
    };
  });
  if (permisos.veCostos && r.costos) {
    const costos = f.transportista ? r.costos.filter((c) => c.transportista_id === f.transportista) : r.costos;
    hojas.push({
      nombre: 'Costos', titulo: [...titulo.slice(0, 1), `${titulo[1]} · USD a ${r.tipoCambio} Bs · viajes por fecha de salida`],
      encabezado: ['Transportista', 'Viajes', 'Con costo', 'Toneladas', 'Total Bs', 'Total $us', 'Por viaje Bs', 'Por viaje $us', 'Por TN Bs', 'Por TN $us', 'Vs. su ruta (%)'],
      filas: costos.map((c) => [c.transportista, c.viajes, c.conCosto, r2(c.toneladas), r2(c.costoBs), r2(c.costoUsd), r2(c.porViajeBs), r2(c.porViajeUsd), r2(c.porTnBs), r2(c.porTnUsd), pct(c.difRuta)]),
    });
    hojas.push({
      nombre: 'Rutas', titulo,
      encabezado: ['Ruta', 'Viajes', 'Promedio por TN Bs', 'Promedio por TN $us', 'Transportistas'],
      filas: (r.rutas ?? []).map((x) => [x.ruta, x.viajes, r2(x.porTnBs), r2(x.porTnUsd), x.transportistas.map((t) => t.transportista).join(', ')]),
    });
  }
  const libro = libroXlsx(hojas);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="transportistas-${f.desde}-a-${f.hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
