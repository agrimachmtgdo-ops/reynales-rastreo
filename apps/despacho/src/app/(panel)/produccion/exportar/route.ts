import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx } from '@/lib/xlsx';
import { cargarPlan } from '@/lib/planServidor';
import { entregaDesde, fechaCorta, nombreDia } from '@/lib/planProduccion';
import { empresaPublica } from '@/lib/empresa';
import { armarLibres, cargarCapacidadLineas } from '@/lib/libresServidor';
import { DIAS_LIBRES } from '@/lib/libres';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';

const t = (kg: number) => Math.round(kg / 100) / 10;

/** Plan de producción en Excel: 14 días, horizonte completo (70 días), 8 semanas, resumen, libres, faltantes, materia prima y clases. */
async function generar() {
  const supabase = await crearClienteServidor();
  const [datos, lineas] = await Promise.all([cargarPlan(supabase), cargarCapacidadLineas(supabase)]);
  const { hoy, planes, paradas, error } = datos;
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const libres = error ? {} : armarLibres(datos, lineas);
  const titulo = [`${(await empresaPublica()).nombre_corto} · Plan de producción`, `Generado el ${formatoFecha(hoy)} · toneladas`];
  const libro = libroXlsx([
    {
      nombre: 'Próximos 14 días',
      titulo,
      encabezado: ['Producto', 'Día', 'Fecha', 'Parada', 'Pedidos (t)', 'Sin fecha de carga, en su plazo (t)', 'Producir sugerido (t)', 'Se libera (t)', 'Stock con el plan (t)', 'Stock sin producir (t)'],
      anchos: [22, 8, 12, 10, 12, 14, 14, 12, 14, 14],
      filas: planes.flatMap((p) => p.dias.map((d) => [
        p.producto.nombre, nombreDia(d.fecha), formatoFecha(d.fecha), d.parada ? 'Sí' : '',
        t(d.pedidoKg), t(d.sinFechaKg), t(d.producirKg), t(d.liberaKg), t(d.stockKg), t(d.stockSinPlanKg),
      ])),
    },
    {
      nombre: 'Horizonte completo',
      titulo,
      encabezado: ['Producto', 'Fecha', 'Parada', 'Pedidos (t)', 'Producir sugerido (t)', 'Se libera (t)', 'Stock con el plan (t)'],
      anchos: [22, 12, 10, 12, 14, 12, 14],
      filas: planes.flatMap((p) => p.horizonte.map((d) => [
        p.producto.nombre, formatoFecha(d.fecha), d.parada ? 'Sí' : '', t(d.pedidoKg), t(d.producirKg), t(d.liberaKg), t(d.stockKg),
      ])),
    },
    {
      nombre: '8 semanas',
      titulo,
      encabezado: ['Producto', 'Semana del', 'Hasta', 'Pedidos (t)', 'Producir sugerido (t)'],
      anchos: [22, 12, 12, 12, 14],
      filas: planes.flatMap((p) => p.semanas.map((s) => [p.producto.nombre, formatoFecha(s.desde), formatoFecha(s.hasta), t(s.pedidoKg), t(s.producirKg)])),
    },
    {
      nombre: 'Resumen',
      titulo,
      encabezado: ['Producto', 'Liberado hoy (t)', 'En proceso (t)', 'Atrasado (t)', 'Sin fecha de carga (t)', 'Pedidos sin programar (t)', 'Pedidos 14 días (t)', 'Producir (t)', 'Quiebre', 'Faltante aun a capacidad', 'Capacidad (t/día)', 'Origen de la capacidad', 'Días hasta liberar', 'Stock de seguridad (t)'],
      anchos: [22, 12, 12, 12, 12, 14, 14, 12, 18, 20, 14, 20, 12, 14],
      filas: [
        ...planes.map((p) => [
          p.producto.nombre, t(p.liberadoKg), t(p.enProcesoKg), t(p.atrasadoKg), t(p.sinFechaKg), t(p.sinProgramarKg), t(p.pedidosKg), t(p.producirKg),
          p.quiebre ? `${fechaCorta(p.quiebre.fecha)} (faltan ${t(p.quiebre.faltaKg)} t)` : '',
          p.tardeDesde ? `${fechaCorta(p.tardeDesde)} (hasta ${t(p.tardeKg)} t)` : '',
          p.producto.capacidadKg == null ? 'Sin límite' : t(p.producto.capacidadKg), p.producto.capacidadFuente ?? '', p.producto.diasLiberacion, t(p.producto.seguridadKg),
        ]),
        ...paradas.map((pa) => [`Parada: ${pa.motivo}`, formatoFecha(pa.fecha)]),
      ],
    },
    {
      nombre: `Libres ${DIAS_LIBRES} días`,
      titulo,
      encabezado: ['Producto', `Libres a ${DIAS_LIBRES} días (t)`, 'Entrega desde (1 t)', 'Limitado por materia prima', 'Pedidos que salen tarde aun a capacidad', 'Baja del stock de seguridad desde', 'Capacidad sin medir'],
      anchos: [22, 14, 14, 14, 18, 18, 12],
      filas: planes.map((p) => {
        const l = libres[p.producto.producto_id];
        const desde = l && l.libresKg != null ? entregaDesde(l, 1000) : null;
        return [p.producto.nombre, l?.libresKg == null ? 'Sin capacidad' : t(l.libresKg), desde ? formatoFecha(desde) : '',
          l?.limitaMateriaPrima ? 'Sí' : '', l?.conAtraso ? 'Sí' : '', l?.faltaDesde ? formatoFecha(l.faltaDesde) : '', l?.sinMedir ? 'Sí' : ''];
      }),
    },
    {
      nombre: 'Faltantes y riesgos',
      titulo,
      encabezado: ['Qué', 'Producto o materia prima', 'Desde', 'Toneladas', 'Detalle'],
      anchos: [22, 26, 12, 12, 50],
      filas: [
        ...planes.filter((p) => p.atrasadoKg > 0).map((p) => ['Pedidos atrasados', p.producto.nombre, formatoFecha(hoy), t(p.atrasadoKg), 'Fecha de carga o plazo ya pasado: cuentan hoy']),
        ...planes.filter((p) => p.quiebre).map((p) => ['Quiebre sin producir', p.producto.nombre, formatoFecha(p.quiebre!.fecha), t(p.quiebre!.faltaKg), 'Si no se produce nada']),
        ...planes.filter((p) => p.tardeKg > 0).map((p) => ['Pedidos en riesgo', p.producto.nombre, formatoFecha(p.tardeDesde!), t(p.tardeKg), 'Aun con el plan no se llega a tiempo: revisar el Programa con comercial']),
        ...planes.filter((p) => p.sinFechaKg > 0).map((p) => ['Sin fecha de carga', p.producto.nombre, p.sinFechaHasta ? formatoFecha(p.sinFechaHasta) : '', t(p.sinFechaKg), 'Contados en su fecha límite de entrega']),
        ...datos.materiaPrima.materias.filter((m) => m.faltaDesde).map((m) => ['Falta materia prima', m.nombre, formatoFecha(m.faltaDesde!), t(m.faltaKg), `Líneas: ${m.lineas.join(', ')}`]),
        ...datos.materiaPrima.materias.flatMap((m) => m.atrasados.map((a) => ['Arribo atrasado', m.nombre, formatoFecha(a.fecha), t(a.kg), a.proveedor ?? ''])),
        ...datos.clases.flatMap((c) => c.clases.filter((k) => k.saldoKg < -0.5).map((k) => ['Clase que no alcanza', k.nombre, '', t(-k.saldoKg), `${c.nombre}: stock + esperado menos pedidos de 14 días`])),
        ...datos.materiaPrima.lineasSinMP.map((l) => ['Línea sin materia prima', l, '', '', 'No se controla si alcanza la materia prima']),
      ],
    },
    {
      nombre: 'Materia prima',
      titulo,
      encabezado: ['Materia prima', 'Fecha', 'Entra (t)', 'Rechazo de otra línea (t)', 'Consume (t)', 'Queda (t)'],
      anchos: [26, 12, 12, 14, 12, 12],
      filas: datos.materiaPrima.materias.flatMap((m) => m.dias.map((d) => [m.nombre, formatoFecha(d.fecha), t(d.entradaKg), t(d.rechazoKg), t(d.consumoKg), t(d.stockKg)])),
    },
    {
      nombre: 'Clases',
      titulo,
      encabezado: ['Producto', 'Clase', 'Liberado (t)', 'En proceso (t)', 'Sale del grano (%)', 'Esperado 14 días (t)', 'Pedidos 14 días (t)', 'Pedidos sin clase (t)', 'Saldo (t)'],
      anchos: [22, 18, 12, 12, 12, 14, 14, 14, 12],
      filas: datos.clases.flatMap((c) => c.clases.map((k) => [c.nombre, k.nombre, t(k.liberadoKg), t(k.enProcesoKg),
        k.participacion == null ? '' : Math.round(k.participacion * 1000) / 10, t(k.esperadoKg), t(k.pedidosKg), t(k.pedidosBaseKg), t(k.saldoKg)])),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="plan-produccion-${hoy}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
