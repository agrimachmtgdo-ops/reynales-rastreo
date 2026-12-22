import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { nombrePresentacion } from '@/lib/lotes';
import { libroXlsx } from '@/lib/xlsx';
import { nombreEstadoLote, nombreMotivo, ordenarFefo, situacionVencimiento, TIPOS_MOVIMIENTO, type LoteProducido } from '@/lib/lotesProducidos';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

/** Inventario de lotes en Excel: hoja de saldos (con saldo, FEFO) y hoja de movimientos. */
async function generar(peticion: Request) {
  const producto = new URL(peticion.url).searchParams.get('producto');
  const supabase = await crearClienteServidor();
  let consulta = supabase.from('lotes_producidos')
    .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg, observaciones, creado_en, producto:productos(nombre)')
    .eq('clase', 'terminado').limit(5000);
  if (producto && /^[0-9a-f-]{36}$/i.test(producto)) consulta = consulta.eq('producto_id', producto);
  const { data, error } = await consulta;
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const lotes = (data ?? []) as unknown as LoteProducido[];
  const ids = lotes.map((l) => l.id);
  const { data: movs } = ids.length
    ? await supabase.from('movimientos_lote').select('lote_id, tipo, motivo_tipo, unidades, kg, motivo, creado_en').in('lote_id', ids).order('creado_en')
    : { data: [] };
  const porId = new Map(lotes.map((l) => [l.id, l]));
  const hoy = hoyBolivia();
  const titulo = [`${(await empresaPublica()).nombre_corto} · Inventario de lotes`, `Generado el ${formatoFecha(hoy)}`];
  const libro = libroXlsx([
    {
      nombre: 'Inventario',
      titulo,
      encabezado: ['Lote', 'Producto', 'Presentación', 'Nave', 'Calidad', 'Producido', 'Vence', 'Días para vencer', 'Saldo (unidades)', 'Saldo (kg)', 'Producido (kg)', 'Origen'],
      anchos: [16, 22, 18, 10, 14, 12, 12, 10, 12, 12, 12, 16],
      filas: ordenarFefo(lotes.filter((l) => Number(l.saldo_kg) > 0)).map((l) => [
        l.codigo, l.producto?.nombre, nombrePresentacion(l.presentacion), l.nave, nombreEstadoLote(l.estado),
        formatoFecha(l.fecha_produccion), l.vence ? formatoFecha(l.vence) : '', situacionVencimiento(l.vence, hoy)?.dias ?? '',
        l.saldo_unidades, Number(l.saldo_kg), Number(l.kg_producidos), l.origen === 'inventario_inicial' ? 'Inventario inicial' : 'Producción',
      ]),
    },
    {
      nombre: 'Movimientos',
      titulo,
      encabezado: ['Fecha', 'Lote', 'Producto', 'Movimiento', 'Tipo de ajuste', 'Unidades', 'Kg', 'Motivo'],
      anchos: [18, 16, 22, 18, 18, 10, 12, 40],
      filas: (movs ?? []).map((m) => {
        const l = porId.get(m.lote_id);
        return [new Date(m.creado_en).toLocaleString('es-BO', { timeZone: 'America/La_Paz' }), l?.codigo, l?.producto?.nombre,
          TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo, nombreMotivo(m.motivo_tipo), m.unidades, Number(m.kg), m.motivo];
      }),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="inventario-lotes-${hoy}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
