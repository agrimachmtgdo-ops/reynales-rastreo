import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { cargarAdopcion, cargarMetasAdopcion } from '@/lib/adopcionServidor';
import { DEFINICION_ADOPCION, TEXTO_ESTADO_ADOPCION, casos, deLaSemana, domingoDe, gpsUtil, indicadores, lunesDe, porTransportista, senalDe, debePrueba, pruebaCompleta, fechaBolivia } from '@/lib/adopcion';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda } from '@/lib/xlsx';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const pct = (n: number | null) => (n === null ? null : Math.round(n * 1000) / 10);
const siNo = (b: boolean | null) => (b === null ? null : b ? 'Sí' : 'No');

/** Adopción del piloto de una semana en Excel: indicadores, transportistas, casos a revisar y camiones. */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) return new Response('Sin permiso.', { status: 403 });
  const pedida = new URL(peticion.url).searchParams.get('semana');
  const lunes = lunesDe(pedida && /^\d{4}-\d{2}-\d{2}$/.test(pedida) ? pedida : hoyBolivia());
  const [{ datos, error }, { metas }] = await Promise.all([cargarAdopcion(lunes, domingoDe(lunes)), cargarMetasAdopcion()]);
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const semana = deLaSemana(datos, lunes);
  const titulo = [`${(await empresaPublica()).nombre_corto} · Adopción del piloto`,
    `Semana del ${formatoFecha(lunes)} al ${formatoFecha(domingoDe(lunes))} · generado el ${formatoFecha(hoyBolivia())} · GPS útil = señal en al menos ${metas.senal_viaje_pct} % del viaje`];

  const libro = libroXlsx([
    {
      nombre: 'Indicadores', titulo, anchos: [26, 10, 10, 12, 10, 14, 60],
      encabezado: ['Indicador', 'Cumplen', 'Total', 'Resultado (%)', 'Meta (%)', 'Estado', 'Qué cuenta como «cumple»'],
      filas: indicadores(semana, metas).map((r): Celda[] => [DEFINICION_ADOPCION[r.id].nombre, r.cumplen, r.total, pct(r.pct), r.meta, TEXTO_ESTADO_ADOPCION[r.estado], DEFINICION_ADOPCION[r.id].cumple]),
    },
    {
      nombre: 'Transportistas', titulo, anchos: [30, 8, 10, 10, 10, 10, 10, 10],
      encabezado: ['Transportista', 'Viajes', 'GPS útil', 'Con GPS medido', 'Prueba completa', 'Entregados', 'Con ticket', 'Tramo 1'],
      filas: porTransportista(semana.camiones, metas).map((f) => [f.transportista, f.viajes, f.gps.cumplen, f.gps.total, f.prueba.cumplen, f.prueba.total, f.ticket.cumplen, f.ticket.total]),
    },
    {
      nombre: 'Casos a revisar', titulo, anchos: [22, 12, 16, 26, 12, 22, 16, 50],
      encabezado: ['Indicador', 'Fecha', 'Misión', 'Transportista', 'Placa', 'Chofer', 'Teléfono', 'Qué pasó'],
      filas: casos(semana, metas).map((c) => [DEFINICION_ADOPCION[c.indicador].nombre, formatoFecha(c.fecha), c.mision, c.transportista, c.placa, c.chofer, c.telefono, c.motivo]),
    },
    {
      nombre: 'Camiones', titulo, anchos: [16, 8, 26, 12, 22, 12, 12, 10, 10, 10, 14],
      encabezado: ['Misión', 'Tramo', 'Transportista', 'Placa', 'Chofer', 'Salida', 'Etapa', 'Señal (%)', 'GPS útil', 'Ticket', 'Prueba completa'],
      filas: semana.camiones.map((c) => [c.mision, c.tramo, c.transportista, c.placa, c.chofer, formatoFecha(fechaBolivia(c.salida)), c.etapa, pct(senalDe(c)),
        siNo(gpsUtil(c, metas)), c.tramo === 1 ? siNo(c.con_ticket) : null, debePrueba(c) ? siNo(pruebaCompleta(c)) : null]),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="adopcion-piloto-${lunes}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
