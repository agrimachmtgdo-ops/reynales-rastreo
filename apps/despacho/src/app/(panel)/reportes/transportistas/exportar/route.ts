import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { armarResumen } from '@/lib/evaluacionResumen';
import { INDICADORES, TEXTO_ESTADO, VENTANA_DIAS, type Tramo } from '@/lib/evaluacion';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda, type Hoja } from '@/lib/xlsx';
import { leerFiltrosEvaluacion } from '../filtros';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const r1 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 10) / 10);
const r2 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 100) / 100);
const pct = (n: number | null | undefined) => (n === null || n === undefined ? null : Math.round(n * 1000) / 10);

/** Reportes R3a: evaluación de transportistas en Excel (puntaje por tramo y, con permiso, costos por ruta del tramo). */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (permisos.soloClientesPropios) return new Response('Sin permiso.', { status: 403 });
  const f = leerFiltrosEvaluacion(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const r = await armarResumen(f.desde, f.hasta, permisos.veCostos);
  if (r.error) return new Response(`No se pudo exportar: ${r.error}`, { status: 500 });
  const filas = f.transportista ? r.filas.filter((x) => x.transportista_id === f.transportista) : r.filas;
  const titulo = [`${(await empresaPublica()).nombre_corto} · Evaluación de transportistas`,
    `Ventana de ${VENTANA_DIAS} días del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)} · generado el ${formatoFecha(hoyBolivia())}`];

  const hojas: Hoja[] = ([1, 2] as Tramo[]).map((tramo) => {
    const ind = INDICADORES.filter((i) => i.peso[tramo] > 0);
    return {
      nombre: `Puntaje tramo ${tramo}`, titulo,
      encabezado: ['Puesto', 'Transportista', 'Viajes', 'Puntaje', 'Puntaje 90 días anteriores', 'Estado',
        ...ind.flatMap((i) => [`${i.nombre} (%)`, `${i.nombre} n`, `${i.nombre} puntos (de ${i.peso[tramo]})`]), 'Riesgo', 'Acción sugerida'],
      filas: filas.filter((x) => x.tramo === tramo).map((x): Celda[] => [
        x.puesto, x.transportista, x.viajes, r1(x.puntaje), r1(x.anterior), TEXTO_ESTADO[x.estado],
        ...ind.flatMap((d) => {
          const i = x.indicadores.find((y) => y.id === d.id);
          return [pct(i?.valor), i?.den ?? null, r1(i?.aporte)];
        }),
        x.riesgos.map((y) => y.texto).join(' · ') || null, x.accion,
      ]),
    };
  });
  if (permisos.veCostos && r.costos) {
    for (const tramo of [1, 2] as Tramo[]) {
      const costos = f.transportista ? r.costos[tramo].filter((c) => c.transportista_id === f.transportista) : r.costos[tramo];
      hojas.push({
        nombre: `Costos tramo ${tramo}`, titulo: [titulo[0]!, `${titulo[1]} · en bolivianos · por fecha de salida`],
        encabezado: ['Transportista', 'Viajes', 'Con costo', 'Toneladas', 'Total Bs', 'Por TN Bs', 'Bs por t-km', 'Vs. los demás en sus rutas (%)'],
        filas: costos.map((c) => [c.transportista, c.viajes, c.conCosto, r2(c.toneladas), r2(c.costoBs), r2(c.porTnBs), r2(c.porTnKmBs), pct(c.difRuta)]),
      });
    }
    hojas.push({
      nombre: 'Rutas', titulo,
      encabezado: ['Ruta del tramo', 'Km', 'Viajes', 'Promedio por TN Bs', 'Bs por t-km', 'Transportistas'],
      filas: (r.rutas ?? []).map((x) => [x.ruta, r1(x.distanciaKm), x.viajes, r2(x.porTnBs), r2(x.porTnKmBs), x.transportistas.map((t) => t.transportista).join(', ')]),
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

export const GET = descarga(generar);
