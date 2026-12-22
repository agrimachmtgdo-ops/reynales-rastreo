import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { hoyBolivia } from '@/lib/reportes';
import { entradasPorTipo, mermaYHisExt, type Balance } from '@/lib/balance';
import { SELECT_PARTE, disponibilidad, type ParteDiario } from '@/lib/parteDiario';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const CLASE: Record<string, string> = { materia_prima: 'Materia prima', aditivo: 'Aditivo', subproducto: 'Subproducto' };
const num = (n: unknown) => (n == null || n === '' ? null : Number(n));

/** Parte diario en Excel: una hoja por día con las cifras por línea (las aprobadas, si el parte está aprobado). */
async function generar(peticion: Request) {
  const hoy = hoyBolivia();
  const pedido = new URL(peticion.url).searchParams.get('fecha');
  const fecha = pedido && /^\d{4}-\d{2}-\d{2}$/.test(pedido) ? pedido : hoy;
  const supabase = await crearClienteServidor();
  const [{ data: bal, error }, { data: fila }] = await Promise.all([
    supabase.rpc('balance_dia', { p_fecha: fecha }),
    supabase.from('partes_diarios').select(SELECT_PARTE).eq('fecha', fecha).maybeSingle(),
  ]);
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: error.code === '42501' ? 403 : 500 });
  const parte = fila as unknown as ParteDiario | null;
  const aprobado = parte?.estado === 'aprobado';
  const lineas = (aprobado ? parte!.copia.lineas : (bal ?? [])) as Balance[];
  const metas = aprobado ? parte!.copia.metas ?? {} : {};
  const fechaTexto = fecha.split('-').reverse().join('/');

  const libro = libroXlsx([
    {
      nombre: 'Parte diario',
      titulo: [`${(await empresaPublica()).nombre_corto} · Parte diario de producción`,
        `${fechaTexto} · ${aprobado ? `aprobado${parte!.aprobador?.nombre ? ` por ${parte!.aprobador.nombre}` : ''}` : 'sin aprobar'} · kg y %`],
      encabezado: ['Línea', 'Turnos', 'Soya consumida', 'Aditivos', 'Subproducto recibido', 'Envasado', 'Sacos o big bags', 'Meta del plan',
        'Subproducto a silo', 'Mermas pesadas', 'Mermas estimadas', 'Merma pérdida (kg)', 'Merma % de lo que entró',
        'HIS-EXT (kg)', 'HIS-EXT % de lo que entró', 'Agua evaporada', 'Diferencia no explicada', 'Diferencia %',
        'Diferencia % materia seca', 'Semáforo', 'Rendimiento %', 'Rendimiento solo soya %', 'Paradas (min)', 'Disponibilidad %', 'kWh', 'kWh/t'],
      anchos: [18, 8, 14, 10, 12, 12, 12, 12, 12, 12, 12, 13, 12, 12, 12, 12, 14, 11, 13, 10, 12, 13, 11, 13, 10, 8],
      filas: lineas.map((b) => { const mh = mermaYHisExt(b); return [
        b.linea, b.turnos, num(b.entradas.soya_kg), num(b.entradas.aditivos_kg), num(b.entradas.subproducto_kg), num(b.envasado_kg),
        num(b.envasado_unidades), num(metas[b.linea_id]), num(b.transferido_kg), num(b.merma_kg), num(b.merma_estimada_kg), mh.perdidaKg, mh.perdidaPct,
        mh.hisExtKg, mh.hisExtPct, num(b.agua_kg),
        num(b.diferencia_kg), num(b.diferencia_pct), num(b.diferencia_ms_pct), b.semaforo.replace('_', ' '), num(b.rendimiento_pct),
        num(b.rendimiento_soya_pct), num(b.parada_min), disponibilidad(Number(b.parada_min), b.turnos), num(b.kwh), num(b.kwh_t),
      ]; }),
    },
    {
      nombre: 'Entradas por tipo',
      titulo: ['Entradas por tipo de producto', fechaTexto],
      encabezado: ['Línea', 'Clase', 'Tipo', 'Kg', '% de las entradas', 'Humedad %', 'Lotes', 'Silos', 'Marcado para la línea'],
      anchos: [18, 14, 28, 12, 12, 10, 8, 18, 12],
      filas: lineas.flatMap((b) => entradasPorTipo(b).map((t) => [b.linea, CLASE[t.clase] ?? t.clase, t.producto, num(t.kg), num(t.pct),
        num(t.humedad_pct), t.lotes, t.silos.join(', '), t.no_marcado ? 'No' : 'Sí'])),
    },
    {
      nombre: 'Envasado',
      titulo: ['Envasado por producto y presentación', fechaTexto],
      encabezado: ['Línea', 'Producto', 'Presentación', 'Unidades', 'Kg', 'Lotes'],
      anchos: [18, 26, 14, 10, 12, 30],
      filas: lineas.flatMap((b) => b.envasado.map((e) => [b.linea, e.producto, e.presentacion, num(e.unidades), num(e.kg), e.lotes.filter(Boolean).join(', ')])),
    },
    {
      nombre: 'Mermas',
      titulo: ['Mermas por etapa y motivo', fechaTexto],
      encabezado: ['Línea', 'Etapa', 'Motivo', 'Medición', 'Kg'],
      anchos: [18, 22, 28, 10, 10],
      filas: lineas.flatMap((b) => b.mermas.flatMap((m) => m.motivos.map((x) => [b.linea, m.etapa, x.motivo, m.estimada ? 'Estimado' : 'Pesado', num(x.kg)]))),
    },
    {
      nombre: 'Novedades',
      titulo: ['Novedades del día', fechaTexto],
      encabezado: ['#', 'Novedad'],
      anchos: [4, 90],
      filas: (parte?.novedades ?? []).map((n, i) => [i + 1, n]),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="parte-diario-${fecha}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
