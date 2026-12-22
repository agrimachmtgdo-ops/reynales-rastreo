import { descarga } from '@/lib/supabase/server';
import { fechaHoraBo } from '@/lib/fechas';
import { cargarDatosMes, indicadoresDelMes, leerMes, notasDelMes } from '@/lib/reporteMesServidor';
import { fichasTransportistas, hoyBolivia, servicioPor, tiempos } from '@/lib/reportes';
import { cumplimientoPorCliente, motivoFalla, textoCausa } from '@/lib/cumplimiento';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Hoja } from '@/lib/xlsx';
import { cargarCostos } from '@/lib/costosServidor';
import { hojaCamiones } from '@/lib/costosExcel';
import { resumirCostos } from '@/lib/costos';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const redondear = (n: number | null | undefined, d = 1) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 10 ** d) / 10 ** d);
const porcentaje = (p: number | null | undefined) => (p === null || p === undefined ? null : Math.round(p * 1000) / 10);
const fechaHora = (iso: string | null) =>
  iso ? fechaHoraBo(iso) : null;

/** Reportes R5: el mes en un Excel con una hoja por sección. */
async function generar(req: Request) {
  const url = new URL(req.url);
  const mes = leerMes(url.searchParams.get('mes'));
  const d = await cargarDatosMes(mes);
  if (d.error && d.filas.length === 0 && d.envios.length === 0) return new Response(`No se pudo exportar: ${d.error}`, { status: 500 });
  const titulo = [`${(await empresaPublica()).nombre_corto} · Reporte de ${d.actual.nombre}`, `Del ${formatoFecha(d.actual.desde)} al ${formatoFecha(d.actual.hasta)} · generado el ${formatoFecha(hoyBolivia())}${d.esComercial ? ' · solo sus clientes' : ''}`];

  const hojas: Hoja[] = [
    {
      nombre: 'Resumen', titulo,
      encabezado: ['Indicador', d.actual.nombre, d.previo.nombre, 'Cambio', 'Meta', 'Estado', 'Sobre'],
      filas: indicadoresDelMes(d).map((i) => [i.nombre, i.actual, i.anterior, i.cambio, i.meta, i.estado === 'cumple' ? 'Cumple' : i.estado === 'bajo' ? 'Bajo la meta' : null, i.base]),
    },
    {
      nombre: 'Lo más importante', titulo,
      encabezado: ['Tono', 'Hallazgo'],
      filas: notasDelMes(d).map((n) => [n.tono === 'bien' ? 'Bien' : n.tono === 'atencion' ? 'Atención' : '—', n.texto]),
      anchos: [12, 110],
    },
    {
      nombre: 'Cumplimiento por cliente', titulo,
      encabezado: ['Cliente', 'Envíos medidos', 'OTIF %', 'A tiempo %', 'Completo %', 'TN faltantes'],
      filas: cumplimientoPorCliente(d.envios).map((c) => [c.cliente, c.medidos, porcentaje(c.pctOtif), porcentaje(c.pctATiempo), porcentaje(c.pctCompleto), redondear(c.toneladasFaltantes, 2)]),
    },
    {
      nombre: 'Envíos del programa', titulo,
      encabezado: ['Pedido', 'Envío', 'Cliente', 'Incoterm', 'Destino', 'Se mide', 'Comprometida', 'Real', 'Ventana', 'A tiempo', 'Completo', 'OTIF',
        'Días de atraso', 'Minutos de atraso', 'TN comprometidas', 'TN reales', 'Resultado', 'Causa', 'Misión'],
      filas: d.envios.map((e) => [e.pedido_codigo, e.numero, e.cliente, e.incoterm, e.destino, e.hito === 'carga' ? 'Carga' : 'Entrega',
        formatoFecha(e.comprometida), e.fecha_real ? formatoFecha(e.fecha_real) : null, e.por_hora ? e.ventana ?? null : null,
        e.a_tiempo, e.completo, e.otif, e.dias_atraso, e.minutos_atraso ?? null,
        Number(e.toneladas_comprometidas), e.toneladas_reales === null ? null : Number(e.toneladas_reales),
        e.otif ? 'A tiempo y completo' : motivoFalla(e), e.otif ? null : textoCausa(e.causa), e.mision_codigo]),
    },
    {
      nombre: 'Entregas', titulo,
      encabezado: ['Misión', 'Cliente', 'Destino', 'País', 'Producto', 'Factura', 'Salida', 'Entrega', 'Comprometida', 'Toneladas',
        'Viaje (h)', 'Frontera (h)', 'Atraso (h)', 'Transbordo', 'Documentos completos', 'Incidencias', 'Camiones'],
      filas: d.filas.map((f) => {
        const t = tiempos(f);
        return [f.codigo, f.cliente, f.destino, f.pais, f.producto ?? null, f.factura, fechaHora(f.salida), fechaHora(f.entrega), fechaHora(f.entrega_comprometida),
          f.toneladas === null ? null : Number(f.toneladas), redondear(t.viaje), redondear(t.frontera), redondear(t.retraso),
          f.transbordo, f.docs_completos, f.incidencias, f.camiones.map((c) => c.placa).join(', ')];
      }),
    },
    {
      nombre: 'Por cliente', titulo,
      encabezado: ['Cliente', 'Entregas', 'Toneladas', 'Con llegada estimada', 'Dentro de lo estimado', 'Llegada contra lo estimado %', 'Viaje mediana (h)'],
      filas: servicioPor(d.filas, 'cliente').map((g) => [g.nombre, g.entregas, redondear(g.toneladas, 2), g.conEstimada, g.aTiempo,
        g.conEstimada ? porcentaje(g.aTiempo / g.conEstimada) : null, redondear(g.duracionMediana)]),
    },
  ];
  if (!d.esComercial) {
    hojas.push({
      nombre: 'Transportistas', titulo,
      encabezado: ['Transportista', 'Viajes', 'TN desde fábrica', 'TN desde transbordo', 'Viaje mediana (h)', 'Señal GPS %', 'Viajes con señal baja', 'Con incidencias', 'Etapas del chofer', 'Etapas automáticas', 'Etapas de despacho'],
      filas: fichasTransportistas(d.filas, d.metas.senal_pct / 100).map((t) => [t.nombre, t.viajes, redondear(t.toneladas, 2), redondear(t.toneladasTransbordo, 2), redondear(t.duracionMediana),
        porcentaje(t.pctSenal), t.viajesSenalBaja, t.conIncidencias, t.etapasChofer, t.etapasSistema, t.etapasDespacho]),
    });
  }

  // Reportes R6: hoja de costos para administración, logística y gerencia (si la migración ya está).
  if (d.veCostos) {
    const costos = await cargarCostos(d.actual.desde, d.actual.hasta);
    if (!costos.error) {
      const r = resumirCostos(costos.camiones);
      const lineas = [...titulo, `Costo total Bs ${Math.round(r.total)} · costo por TN ${r.costoPorTn === null ? '—' : `Bs ${Math.round(r.costoPorTn)}`} · ${r.sinTarifa} de ${r.camiones} camiones sin tarifa · en bolivianos`];
      hojas.push(hojaCamiones(costos.camiones, lineas, 'Costos'));
    }
  }

  return new Response(new Uint8Array(libroXlsx(hojas)), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="reporte-${mes}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
