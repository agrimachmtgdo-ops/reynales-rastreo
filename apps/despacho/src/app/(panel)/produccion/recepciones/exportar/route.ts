import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { hoyBolivia } from '@/lib/reportes';
import { formatoHora } from '@/lib/tipos';
import { SELECT_RECEPCION, estadoRecepcion, gradoDeRecepcion, placaTexto, type Recepcion } from '@/lib/recepciones';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

/** Recepciones en Excel desde una fecha (por defecto, los últimos 30 días). */
async function generar(peticion: Request) {
  const hoy = hoyBolivia();
  const pedido = new URL(peticion.url).searchParams.get('desde');
  const desde = pedido && /^\d{4}-\d{2}-\d{2}$/.test(pedido)
    ? pedido : new Date(Date.parse(`${hoy}T00:00:00Z`) - 29 * 86_400_000).toISOString().slice(0, 10);
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('recepciones_planta')
    .select(SELECT_RECEPCION)
    .gte('fecha', `${desde}T00:00:00-04:00`).order('fecha').limit(10000);
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const filas = (data ?? []) as unknown as Recepcion[];
  const libro = libroXlsx([{
    nombre: 'Recepciones',
    titulo: [`${(await empresaPublica()).nombre_corto} · Recepciones de soya y aditivos`, `Desde ${desde.split('-').reverse().join('/')} · kg y %`],
    encabezado: ['Fecha', 'Tipo', 'Producto', 'Lote', 'Proveedor', 'Código', 'Zona', 'Placa', 'Guía', 'Ticket entrada', 'Ticket salida', 'Salida', 'Bruto', 'Tara', 'Neto físico', 'Humedad', 'Impurezas',
      'Dañado', 'Inmaduro', 'Partido', 'Dañado por calor', 'Otros colores', 'Enfermedades', 'Olor', 'Insectos vivos',
      'Desc. humedad %', 'Desc. impurezas %', 'Grado', 'Descuento comercial', 'Peso líquido', 'Decisión', 'Motivo de la decisión',
      'Silo', 'Saldo del lote', 'Estado', 'Motivo de anulación'],
    anchos: [14, 9, 26, 13, 26, 10, 14, 11, 11, 12, 12, 14, 10, 10, 12, 10, 10, 9, 9, 9, 10, 10, 11, 9, 9, 12, 12, 8, 14, 12, 14, 28, 9, 12, 10, 28],
    filas: filas.map((r) => [
      formatoHora(r.fecha), r.tipo === 'aditivo' ? 'Aditivo' : 'Soya', r.producto?.nombre, r.lote?.codigo, r.proveedor?.nombre, r.proveedor?.codigo, r.proveedor?.zona, placaTexto(r.placa), r.guia,
      r.ticket_entrada ?? null, r.ticket_salida ?? null, r.salida_en ? formatoHora(r.salida_en) : null,
      Number(r.bruto_kg), r.tara_kg == null ? null : Number(r.tara_kg), r.anulada_en ? 0 : r.neto_kg == null ? null : Number(r.neto_kg), Number(r.humedad_pct), r.impurezas_pct == null ? null : Number(r.impurezas_pct),
      r.danado_pct == null ? null : Number(r.danado_pct),
      ...([r.inmaduro_pct, r.partido_pct, r.calor_pct, r.otros_colores_pct, r.enfermedades_pct].map((v) => (v == null ? null : Number(v)))),
      r.olor === 'moho' ? 'Moho' : r.olor === 'otro' ? 'Otro' : r.olor === 'normal' ? 'Normal' : null,
      r.insectos_vivos == null ? null : r.insectos_vivos ? 'Sí' : 'No',
      r.descuento_humedad_pct == null ? null : Number(r.descuento_humedad_pct), r.descuento_impurezas_pct == null ? null : Number(r.descuento_impurezas_pct),
      gradoDeRecepcion(r) === 'sin_analisis' ? 'Sin análisis' : r.grado == null ? null : Number(r.grado),
      r.anulada_en ? 0 : Number(r.descuento_kg),
      r.anulada_en || r.neto_kg == null ? null : Number(r.neto_kg) - Number(r.descuento_kg),
      r.decision === 'condicion' ? 'Aceptado con condición' : r.decision === 'rechazada' ? 'Rechazado' : r.decision === 'aceptada' ? 'Aceptado' : null,
      r.decision_motivo ?? null, r.silo?.codigo,
      r.lote ? Number(r.lote.saldo_kg) : null, estadoRecepcion(r).texto, r.motivo_anulacion,
    ]),
  }]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="recepciones-${hoy}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
