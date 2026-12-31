import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { hoyBolivia } from '@/lib/reportes';
import { libroXlsx } from '@/lib/xlsx';
import { formatoHora } from '@/lib/tipos';
import { nombreMotivo, TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import { calcularKardex, constanciaMovimiento, esParcial, recorridoMovimiento, detalleMovimiento, esCorreccion, leerFiltrosKardex, resumenPorLote } from '@/lib/kardexLotes';
import { cargarKardex, textoFiltrosKardex } from '@/lib/kardexLotesServidor';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

/** Kardex general en Excel: hoja de movimientos (todos, sin tope) y hoja de resumen por lote que cuadra el saldo. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const hoy = hoyBolivia();
  const f = leerFiltrosKardex(Object.fromEntries(sp.entries()), hoy);
  const supabase = await crearClienteServidor();
  const [{ movs, opciones, error }, autor] = await Promise.all([cargarKardex(supabase, f), nombreUsuario(supabase)]);
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const { filas, totales: t } = calcularKardex(movs, f);
  const b = t.base;
  const titulo = [`${(await empresaPublica()).nombre_corto} · Kardex de lotes`, textoFiltrosKardex(f, opciones), `Emitido ${formatoHora(new Date().toISOString())} por ${autor} · cifras en kg`,
    `Saldo inicial ${b.inicialKg} + entradas ${b.entradasKg} − salidas ${b.salidasKg} ${b.ajustesKg < 0 ? '−' : '+'} ajustes ${Math.abs(b.ajustesKg)} = saldo final ${b.finalKg} kg${esParcial(f) ? ` · Solo lo filtrado: entradas ${t.entradasKg}, salidas ${t.salidasKg} kg` : ''}`];
  const libro = libroXlsx([
    {
      nombre: 'Movimientos',
      titulo,
      encabezado: ['Registrado', 'Ocurrió', 'Lote', 'Producto / calibre', 'Movimiento', 'Tipo de ajuste', 'Origen', 'Destino', 'Trasladado (kg)', 'Ingreso (unidades)', 'Ingreso (kg)', 'Egreso (unidades)', 'Egreso (kg)', 'Saldo del lote (kg)', 'Saldo (unidades)', 'Motivo', 'Corrige un error', 'Posible doble descuento', 'Misión, nota o turno', 'Método', 'Confirmó', 'Estado', 'Registró'],
      anchos: [18, 18, 16, 24, 20, 20, 24, 24, 12, 11, 12, 11, 12, 14, 12, 40, 10, 12, 26, 18, 28, 28, 18],
      filas: filas.map(({ m, saldoKg, saldoUnidades, dobleDescuento }) => { const via = recorridoMovimiento(m), c = constanciaMovimiento(m), entero = !m.salidaDe; return [
        formatoHora(m.creado_en), c.ocurrido ? formatoHora(c.ocurrido) : '', m.lote?.codigo, m.lote?.producto?.nombre,
        m.tipo === 'produccion' && m.evento ? 'Envasado en turno' : TIPOS_MOVIMIENTO[m.tipo] ?? m.tipo,
        nombreMotivo(m.motivo_tipo), via.origen, via.destino, entero ? null : Number(m.kg),
        entero && Number(m.kg) > 0 ? m.unidades : null, entero && Number(m.kg) > 0 ? Number(m.kg) : null,
        Number(m.kg) < 0 && m.unidades != null ? Math.abs(m.unidades) : null, Number(m.kg) < 0 ? -Number(m.kg) : null,
        saldoKg, saldoUnidades, m.motivo,
        esCorreccion(m) ? 'Sí' : '', dobleDescuento ? 'Sí' : '', detalleMovimiento(m), c.metodo, c.autorizacion, c.estado, m.usuario?.nombre,
      ]; }),
    },
    {
      nombre: 'Resumen por lote',
      titulo,
      encabezado: ['Lote', 'Producto / calibre', 'Saldo inicial (kg)', 'Entradas (kg)', 'Salidas (kg)', 'Ajustes (kg)', 'N.º de ajustes', 'Saldo final (kg)'],
      anchos: [16, 24, 14, 14, 14, 14, 10, 14],
      filas: resumenPorLote(movs, f).map((x) => [x.codigo, x.producto, x.inicialKg, x.entradasKg, x.salidasKg, x.ajustesKg, x.ajustes, x.finalKg]),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="kardex-lotes-${f.desde}-al-${f.hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
