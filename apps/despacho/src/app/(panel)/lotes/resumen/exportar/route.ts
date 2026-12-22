import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { libroXlsx } from '@/lib/xlsx';
import { formatoHora } from '@/lib/tipos';
import { ajustesNetoKg, leerFiltrosResumen, salidaNetaKg, textoFiltrosResumen, type CifrasResumen } from '@/lib/resumenProductoLotes';
import { cargarResumenProducto } from '@/lib/resumenProductoLotesServidor';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

/** Resumen por producto en Excel: una fila por producto y por calibre, más el total; cifras en kg. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltrosResumen(Object.fromEntries(sp.entries()), hoy);
  const supabase = await crearClienteServidor();
  const [{ resultado: r, comparado, error }, autor] = await Promise.all([cargarResumenProducto(supabase, f, hoy), nombreUsuario(supabase)]);
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const cifras = (c: CifrasResumen) => [
    c.inicialKg, c.produccionKg, c.inventarioInicialKg, c.otrosIngresosKg, c.ajustesMasKg, -c.ajustesMenosKg, ajustesNetoKg(c), c.ajustes,
    c.cargadoKg, c.corregidoKg, salidaNetaKg(c), c.otrasSalidasKg, c.finalKg, c.finalUnidades || null, c.lotesConSaldo,
    comparado ? (c.diferenciaKg ? c.diferenciaKg : 'Sí') : '',
  ];
  const filas: (string | number | null)[][] = [];
  for (const g of r.grupos) {
    filas.push([g.nombre, f.vista === 'calibre' && g.filas.length ? 'Total del producto' : '', ...cifras(g)]);
    if (f.vista === 'calibre') for (const x of g.filas) filas.push([g.nombre, x.etiqueta, ...cifras(x)]);
  }
  filas.push(['TOTAL', '', ...cifras(r.total)]);
  const libro = libroXlsx([{
    nombre: 'Resumen por producto',
    titulo: [`${(await empresaPublica()).nombre_corto} · Lotes: resumen por producto`, textoFiltrosResumen(f), `Emitido ${formatoHora(new Date().toISOString())} por ${autor} · cifras en kg · salida neta = cargado − corregido (devuelto del camión)`],
    encabezado: ['Producto', 'Calibre', 'Saldo inicial', 'Producción', 'Inventario inicial', 'Otros ingresos', 'Ajustes +', 'Ajustes −', 'Ajustes neto', 'N.º de ajustes',
      'Cargado', 'Corregido (devuelto)', 'Salida neta a clientes', 'Otras salidas', 'Saldo final', 'Saldo (sacos)', 'Lotes con saldo', comparado ? 'Cuadra con lotes (o diferencia kg)' : ''],
    anchos: [22, 18, 13, 13, 14, 13, 12, 12, 12, 9, 13, 14, 15, 12, 13, 11, 10, 18],
    filas,
  }]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="resumen-lotes-${f.clase}-${f.desde}-al-${f.hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
