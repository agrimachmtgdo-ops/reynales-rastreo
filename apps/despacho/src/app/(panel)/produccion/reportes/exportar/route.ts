import { crearClienteServidor } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { hoyBolivia } from '@/lib/reportes';
import { empresaPublica } from '@/lib/empresa';
import type { ResumenLinea } from '@/lib/resumenProduccion';
import {
  CATEGORIAS, kgHoraDudoso, paretoParadas, presentacionTexto, porEquipo, porProducto, rendimientoPorDia, TIPOS_PARADA, totalesTurnos,
  type ParadaProduccion, type TurnoProduccion,
} from '@/lib/reportesProduccion';

export const dynamic = 'force-dynamic';

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const ESTADO: Record<string, string> = { abierto: 'Abierto', cerrado: 'Por aprobar', aprobado: 'Aprobado' };
const FUENTE: Record<string, string> = { horometro: 'Horómetro', mixta: 'Horómetro y horario', horario: 'Horario del turno' };
const fechaTexto = (f: string) => f.split('-').reverse().join('/');

/** Reportes de producción en Excel: las tres pestañas de P3, una hoja cada una, con el mismo período y línea. */
export async function GET(peticion: Request) {
  const q = new URL(peticion.url).searchParams;
  const hoy = hoyBolivia();
  const hasta = FECHA.test(q.get('hasta') ?? '') ? q.get('hasta')! : hoy;
  const desdeQ = q.get('desde') ?? '';
  const desde = FECHA.test(desdeQ) && desdeQ <= hasta ? desdeQ : new Date(Date.parse(`${hasta}T00:00:00Z`) - 6 * 86_400_000).toISOString().slice(0, 10);
  const lineaQ = q.get('linea') ?? '';
  const linea = /^[0-9a-f-]{36}$/.test(lineaQ) ? lineaQ : null;
  const args = { p_desde: desde, p_hasta: hasta, p_linea: linea };

  const supabase = await crearClienteServidor();
  const [t, p, r] = await Promise.all([
    supabase.rpc('turnos_produccion', args), supabase.rpc('paradas_produccion', args), supabase.rpc('resumen_produccion', args),
  ]);
  const error = t.error ?? p.error ?? r.error;
  if (error) return new Response(`No se pudo exportar: ${error.message}`, { status: error.code === '42501' ? 403 : 500 });
  const turnos = (t.data ?? []) as TurnoProduccion[];
  const paradas = (p.data ?? []) as ParadaProduccion[];
  const resumen = ((r.data ?? []) as ResumenLinea[]).filter((x) => x.turnos > 0);
  const empresa = (await empresaPublica()).nombre_corto;
  const periodo = `${fechaTexto(desde)} al ${fechaTexto(hasta)}`;
  const tot = totalesTurnos(turnos);
  const rend = rendimientoPorDia(resumen, turnos);

  const libro = libroXlsx([
    {
      nombre: 'Producción por turno',
      titulo: [`${empresa} · Producción por turno`, `${periodo} · kg y horas · provisional = turno sin aprobar`],
      encabezado: ['Fecha', 'Turno', 'Línea', 'Producto', 'Envasado kg', 'Unidades', 'Estimado a silos kg', 'Horas de turno', 'Horas de marcha',
        'Fuente de la marcha', 'kg por hora de marcha', 'Disponibilidad %', 'Paradas min', 'Estado'],
      anchos: [11, 12, 18, 30, 12, 10, 13, 10, 10, 16, 12, 12, 10, 12],
      filas: [
        ...turnos.map((x) => [fechaTexto(x.fecha), x.turno ?? '', x.linea,
          x.productos.map((pp) => `${pp.producto} (${presentacionTexto(pp.presentacion)})`).join(' · '),
          Number(x.envasado_kg), Number(x.envasado_unidades), x.estimado ? Number(x.llenado_kg) : null, Number(x.horario_h), Number(x.marcha_h),
          FUENTE[x.fuente] ?? x.fuente, Number(x.marcha_h) > 0 && !kgHoraDudoso(x) ? Math.round(Number(x.envasado_kg) / Number(x.marcha_h)) : null,
          x.disponibilidad_pct === null ? null : Number(x.disponibilidad_pct), Number(x.parada_min), ESTADO[x.estado] ?? x.estado]),
        ['Total', `${tot.turnos} turnos`, '', '', tot.envasadoKg, tot.unidades, tot.llenadoKg || null, tot.horarioH, tot.marchaH, '', tot.kgPorHora, tot.disponibilidadPct, tot.paradaMin, ''],
      ],
    },
    {
      nombre: 'Por producto',
      titulo: ['Envasado por producto y presentación', periodo],
      encabezado: ['Producto', 'Presentación', 'Unidades', 'Kg', '% del envasado'],
      anchos: [28, 14, 10, 12, 12],
      filas: porProducto(turnos).map((x) => [x.producto, presentacionTexto(x.presentacion), x.unidades, x.kg, x.pct]),
    },
    {
      nombre: 'Paradas por motivo',
      titulo: ['Paradas por motivo (de más a menos tiempo)', periodo],
      encabezado: ['Motivo', 'Categoría', 'Tipo', 'Minutos', 'Veces', '% del tiempo', '% acumulado'],
      anchos: [28, 14, 16, 10, 8, 12, 12],
      filas: paretoParadas(paradas).map((x) => [x.motivo, x.categoria ? CATEGORIAS[x.categoria] ?? x.categoria : 'Sin categoría', TIPOS_PARADA[x.tipo], x.minutos, x.veces, x.pct, x.acumuladoPct]),
    },
    {
      nombre: 'Fallas por equipo',
      titulo: ['Fallas mecánicas o eléctricas por equipo · MTBF = horas de marcha ÷ fallas · MTTR = minutos ÷ fallas', periodo],
      encabezado: ['Equipo', 'Línea', 'Horas de marcha', 'Fallas', 'Minutos', 'MTBF h', 'MTTR min'],
      anchos: [24, 18, 12, 8, 10, 10, 10],
      filas: porEquipo(paradas, turnos).map((x) => [x.equipo, x.linea, x.marchaH, x.fallas, x.minutos, x.mtbfH, x.mttrMin]),
    },
    {
      nombre: 'Detalle de paradas',
      titulo: ['Detalle de paradas', periodo],
      encabezado: ['Fecha', 'Turno', 'Línea', 'Motivo', 'Categoría', 'Tipo', 'Equipo', 'Inicio', 'Fin', 'Minutos', 'Estado del turno', 'Nota'],
      anchos: [11, 12, 18, 26, 13, 15, 20, 8, 8, 9, 13, 30],
      filas: paradas.map((x) => [fechaTexto(x.fecha), x.turno ?? '', x.linea, x.motivo, x.categoria ? CATEGORIAS[x.categoria] ?? x.categoria : '',
        TIPOS_PARADA[x.tipo], x.equipo ?? '', x.inicio?.slice(11, 16) ?? '', x.fin?.slice(11, 16) ?? '', x.abierta ? null : Number(x.minutos),
        ESTADO[x.estado_turno] ?? x.estado_turno, x.nota ?? '']),
    },
    {
      nombre: 'Rendimiento por día',
      titulo: ['Rendimiento por día y calibre (líneas pesadas) · kg de cada calibre ÷ soya del cierre del día', periodo],
      encabezado: ['Fecha', 'Línea', 'Soya kg', ...rend.calibres.flatMap((c) => [`${c} kg`, `${c} %`]), 'HIS-EXT kg', 'Descarte kg', 'Rendimiento %', 'Provisional'],
      anchos: [11, 18, 12, ...rend.calibres.flatMap(() => [11, 8]), 11, 11, 12, 10],
      filas: rend.filas.map((f) => [fechaTexto(f.fecha), f.linea, f.soyaKg,
        ...rend.calibres.flatMap((c) => { const v = f.calibres[c] ?? 0; return [v || null, v && f.soyaKg ? Math.round((v / f.soyaKg) * 1000) / 10 : null]; }),
        f.hisExtKg || null, f.descarteKg || null, f.sinCierre ? null : f.rendimientoPct, f.provisional ? 'Sí' : 'No']),
    },
  ]);

  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="reportes-produccion-${desde}-al-${hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
