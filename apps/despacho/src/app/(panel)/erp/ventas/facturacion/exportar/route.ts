import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { CLASES_FACTURA, totalesFacturacion, type FilaFactura } from '@/lib/facturacion';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const dia = (f: string | null) => (f ? fechaBo(f) : null);

/** F3 · Control de facturación en Excel: los mismos totales y documentos de la pantalla. */
async function generar(peticion: Request) {
  const p = new URL(peticion.url).searchParams;
  const desde = p.get('desde') ?? ''; const hasta = p.get('hasta') ?? '';
  if (![desde, hasta].every((f) => /^\d{4}-\d{2}-\d{2}$/.test(f))) return new Response('Elija el período.', { status: 400 });
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hasta });
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const filas = (data ?? []) as FilaFactura[];
  const titulo = ['Control de facturación', `Del ${fechaBo(desde)} al ${fechaBo(hasta)}, por fecha de emisión`];
  return respuestaXlsx(libroXlsx([
    { nombre: 'Totales', titulo, encabezado: ['Clase', 'Moneda', 'Documentos', 'Kilos', 'Total', 'Notas de crédito'], texto: [0, 1],
      filas: totalesFacturacion(filas).map((t) => [CLASES_FACTURA[t.clase], t.moneda, t.documentos, t.kg, t.total, t.acreditado]) },
    { nombre: 'Documentos', titulo, encabezado: ['Emisión de la factura', 'Fecha de la venta', 'Clase', 'Documento', 'Factura', 'Sucursal', 'Punto de venta', 'Autorización', 'Pedido', 'Planta', 'Cliente', 'NIT o CI', 'Moneda', 'Kilos', 'Total', 'Notas de crédito', 'Saldo', 'Estado',
        'Fecha del pedido', 'Último despacho', 'Última entrega', 'Vencimiento', 'Último cobro', 'Observación'], texto: [2, 3, 4, 7, 11],
      filas: filas.map((f) => [dia(f.emision), dia(f.fecha_venta), CLASES_FACTURA[f.clase], f.documento, f.factura ?? 'Sin factura', f.sucursal, f.punto_venta, f.autorizacion, f.pedido, f.planta, f.cliente, f.nit, f.moneda,
        f.kg === null ? null : Number(f.kg), Number(f.total), Number(f.acreditado), f.saldo === null ? null : Number(f.saldo), f.estado === 'anulada' ? 'Anulada' : 'Vigente',
        dia(f.fecha_pedido), dia(f.fecha_despacho), dia(f.fecha_entrega), dia(f.fecha_vencimiento), dia(f.fecha_cobro), f.emision && !f.emision_anotada ? 'Fecha de emisión sin anotar: se usó la de la venta' : null]) },
  ]), `control-de-facturacion-${desde}-${hasta}.xlsx`);
}
export const GET = descarga(generar);
