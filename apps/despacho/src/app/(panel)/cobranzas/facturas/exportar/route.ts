import { detalleError } from '@/lib/errores';
import { completas } from '@/lib/paginar';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda, type Hoja } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { nombreMes } from '@/lib/cobranzas';
import { ESTADO_DOCUMENTO, leerLibro, NOMBRE_MOTIVO, rangoMes, sumaEnLibro, totalesLibro } from '@/lib/ventas';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** E4a · Libro de ventas del mes en Excel para el contador: documentos y totales por moneda (montos como números). */
async function generar(peticion: Request) {
  const url = new URL(peticion.url);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) return new Response('El libro de ventas lo ven administración, gerencia, tesorería y comercial.', { status: 403 });
  const pedido = url.searchParams.get('mes') ?? '';
  const mes = rangoMes(pedido) ? pedido : hoyLaPaz().slice(0, 7);
  const { desde, hasta } = rangoMes(mes)!;
  const { data, error } = await completas((d, h) => supabase.rpc('libro_ventas', { p_desde: desde, p_hasta: hasta }).order('fecha').order('tipo').order('numero').order('id').range(d, h));
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const filas = leerLibro(data);
  const signo = (t: string) => (t === 'nota_credito' ? -1 : 1);
  const documentos: Hoja = {
    nombre: 'Libro de ventas',
    titulo: [`Libro de ventas · ${nombreMes(mes)}`, 'Solo suman las facturas vigentes y las notas de crédito aprobadas (columna «Suma»).'],
    encabezado: ['Fecha', 'Tipo', 'Número', 'Factura de origen', 'Cliente', 'Pedido', 'DEX', 'Fecha DEX', 'Moneda', 'Monto', 'T/C', 'Monto Bs', 'Estado', 'Suma', 'Motivo', 'Nota'],
    filas: filas.map((d): Celda[] => [
      formatoFecha(d.fecha), d.tipo === 'factura' ? 'Factura' : 'Nota de crédito', d.numero, d.factura_numero ?? '', d.cliente, d.pedido_codigo ?? '',
      d.dex_numero ?? '', d.dex_fecha ? formatoFecha(d.dex_fecha) : '', d.moneda, signo(d.tipo) * d.monto, d.tc, signo(d.tipo) * d.monto_bs,
      ESTADO_DOCUMENTO[d.estado].texto, sumaEnLibro(d) ? 'Sí' : 'No', d.motivo ? NOMBRE_MOTIVO[d.motivo] : '', d.nota ?? d.anulado_motivo ?? '',
    ]),
    anchos: [11, 15, 12, 12, 30, 14, 14, 11, 8, 14, 8, 14, 12, 6, 24, 30],
  };
  const totales: Hoja = {
    nombre: 'Totales',
    titulo: [`Totales · ${nombreMes(mes)}`],
    encabezado: ['Moneda', 'Facturas', 'Facturado', 'Notas de crédito', 'Monto notas', 'Venta neta', 'Venta neta Bs'],
    filas: totalesLibro(filas).map((t): Celda[] => [t.moneda, t.facturas, t.facturado, t.cantidadNotas, t.notas, t.neto, t.netoBs]),
    anchos: [8, 10, 14, 16, 14, 14, 14],
  };
  return respuestaXlsx(libroXlsx([documentos, totales]), `libro-ventas-${mes}.xlsx`);
}

export const GET = descarga(generar);
