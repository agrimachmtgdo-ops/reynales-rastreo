import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { CLASES_FACTURA, totalesFacturacion, type FilaFactura } from '@/lib/facturacion';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** F3 · Control de facturación en Excel: los mismos totales y documentos de la pantalla. */
async function generar(peticion: Request) {
  const p = new URL(peticion.url).searchParams;
  const desde = p.get('desde') ?? ''; const hasta = p.get('hasta') ?? '';
  if (![desde, hasta].every((f) => /^\d{4}-\d{2}-\d{2}$/.test(f))) return new Response('Elija el período.', { status: 400 });
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hasta });
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const filas = (data ?? []) as FilaFactura[];
  const titulo = ['Control de facturación', `Del ${fechaBo(desde)} al ${fechaBo(hasta)}`];
  return respuestaXlsx(libroXlsx([
    { nombre: 'Totales', titulo, encabezado: ['Clase', 'Moneda', 'Documentos', 'Kilos', 'Total', 'Notas de crédito'], texto: [0, 1],
      filas: totalesFacturacion(filas).map((t) => [CLASES_FACTURA[t.clase], t.moneda, t.documentos, t.kg, t.total, t.acreditado]) },
    { nombre: 'Documentos', titulo, encabezado: ['Fecha', 'Clase', 'Documento', 'Factura', 'Fecha de la factura', 'Pedido', 'Cliente', 'NIT o CI', 'Moneda', 'Kilos', 'Total', 'Saldo', 'Estado'], texto: [0, 1, 2, 3, 7],
      filas: filas.map((f) => [fechaBo(f.fecha), CLASES_FACTURA[f.clase], f.documento, f.factura ?? 'Sin factura', f.factura_fecha ? fechaBo(f.factura_fecha) : null, f.pedido, f.cliente, f.nit, f.moneda,
        f.kg === null ? null : Number(f.kg), Number(f.total), f.saldo === null ? null : Number(f.saldo), f.estado === 'anulada' ? 'Anulada' : 'Vigente']) },
  ]), `control-de-facturacion-${desde}-${hasta}.xlsx`);
}
export const GET = descarga(generar);
