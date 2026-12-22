import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { CLASES_FACTURA, porRegularizar, totalesFacturacion, type FilaFactura, type VersionReporte } from '@/lib/facturacion';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const dia = (f: string | null) => (f ? fechaBo(f) : null);

/** F3 · Control de facturación en Excel: los mismos totales y documentos de la pantalla. */
async function generar(peticion: Request) {
  const p = new URL(peticion.url).searchParams;
  const desde = p.get('desde') ?? ''; const hasta = p.get('hasta') ?? '';
  if (![desde, hasta].every((f) => /^\d{4}-\d{2}-\d{2}$/.test(f))) return new Response('Elija el período.', { status: 400 });
  const supabase = await crearClienteServidor();
  const version = Number(p.get('version')) || null;
  const { data, error } = version ? await supabase.rpc('erp_facturacion_versiones', { p_desde: desde, p_hasta: hasta }) : await supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hasta });
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const guardada = version ? ((data ?? []) as VersionReporte[]).find((v) => v.version === version) : null;
  if (version && !guardada) return new Response('Esa versión no existe.', { status: 404 });
  const filas = guardada?.filas ?? ((data ?? []) as FilaFactura[]);
  const titulo = ['Control de facturación', `Del ${fechaBo(desde)} al ${fechaBo(hasta)}, por fecha de emisión`,
    ...(guardada ? [`Versión ${guardada.version}, guardada el ${fechaHoraBo(guardada.en)}${guardada.quien ? ` por ${guardada.quien}` : ''}${guardada.motivo ? `. Motivo: ${guardada.motivo}` : ''}`] : [])];
  return respuestaXlsx(libroXlsx([
    { nombre: 'Totales', titulo, encabezado: ['Clase', 'Moneda', 'Documentos', 'Kilos', 'Total', 'Notas de crédito'], texto: [0, 1],
      filas: totalesFacturacion(filas).map((t) => [CLASES_FACTURA[t.clase], t.moneda, t.documentos, t.kg, t.total, t.acreditado]) },
    { nombre: 'Documentos', titulo, encabezado: ['Emisión de la factura', 'Fecha de la venta', 'Clase', 'Documento', 'Factura', 'Sucursal', 'Punto de venta', 'Autorización', 'Pedido', 'Planta', 'Cliente', 'NIT o CI', 'Moneda', 'Kilos', 'Total', 'Notas de crédito', 'Saldo', 'Estado',
        'Fecha del pedido', 'Último despacho', 'Última entrega', 'Vencimiento', 'Último cobro', 'Observación'], texto: [2, 3, 4, 7, 11],
      filas: filas.map((f) => [dia(f.emision), dia(f.fecha_venta), CLASES_FACTURA[f.clase], f.documento, f.factura ?? 'Sin factura', f.sucursal, f.punto_venta, f.autorizacion, f.pedido, f.planta, f.cliente, f.nit, f.moneda,
        f.kg === null ? null : Number(f.kg), Number(f.total), Number(f.acreditado), f.saldo === null ? null : Number(f.saldo), f.estado === 'anulada' ? 'Anulada' : 'Vigente',
        dia(f.fecha_pedido), dia(f.fecha_despacho), dia(f.fecha_entrega), dia(f.fecha_vencimiento), dia(f.fecha_cobro), porRegularizar(f) ? 'Pendiente de regularización: falta la fecha de emisión. No suma en los totales' : null]) },
  ]), `control-de-facturacion-${desde}-${hasta}${version ? `-version-${version}` : ''}.xlsx`);
}
export const GET = descarga(generar);
