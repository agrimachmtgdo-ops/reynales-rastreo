import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx } from '@/lib/xlsx';
import { cargarPlan } from '@/lib/planServidor';
import { fechaCorta, nombreDia } from '@/lib/planProduccion';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const t = (kg: number) => Math.round(kg / 100) / 10;

/** Plan de producción en Excel: 14 días, horizonte completo (70 días), 8 semanas y resumen. */
export async function GET() {
  const { hoy, planes, paradas, error } = await cargarPlan();
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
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
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="plan-produccion-${hoy}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
