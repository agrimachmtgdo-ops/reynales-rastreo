import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { detalleEvento, liquidacion, NOMBRE_ESTADO_EVENTO, NOMBRE_EVENTO, NOMBRE_MOTIVO, nombreMes, reglaVigente, textoRegla, textoUmbral, TIPOS_REGLA } from '@/lib/liquidacion';
import { formatoBs } from '@/lib/costos';
import { hoyBolivia } from '@/lib/reportes';
import { formatoFecha } from '@/lib/pedidos';
import { libroXlsx, type Celda } from '@/lib/xlsx';
import { cargarEventos, leerFiltrosEventos } from '../datos';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const fechaHora = (iso: string | null) => (iso ? new Date(iso).toLocaleString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : null);

/** Reportes R3b: liquidación sugerida, eventos y reglas del mes en Excel (hora de Bolivia, montos en Bs). */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCostos) return new Response('Sin permiso.', { status: 403 });
  const f = leerFiltrosEventos(Object.fromEntries(new URL(peticion.url).searchParams.entries()));
  const { datos, error } = await cargarEventos(f.desde, f.hasta);
  if (!datos) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const filas = liquidacion(datos).filter((x) => !f.transportista || x.transportista_id === f.transportista);
  const eventos = datos.eventos.filter((e) => (!f.transportista || e.transportista_id === f.transportista) && (!f.tipo || e.tipo === f.tipo) && (!f.estado || e.estado === f.estado));
  const titulo = [`${(await empresaPublica()).nombre_corto} · Eventos y liquidación de transportistas`,
    `${nombreMes(f.mes)}${f.parcial ? ' (parcial)' : ''} · del ${formatoFecha(f.desde)} al ${formatoFecha(f.hasta)} · generado el ${formatoFecha(hoyBolivia())} · propuesta, el pago se hace fuera del sistema`];
  const libro = libroXlsx([
    {
      nombre: 'Liquidación', titulo,
      encabezado: ['Transportista', 'Viajes', 'Eventos que cuentan', 'Sin monto', 'Penalidad Bs', 'Incentivo Bs', 'Neto sugerido Bs', 'Por revisar'],
      filas: filas.map((x): Celda[] => [x.transportista, x.viajes, x.cuentan, x.sinMonto, x.penalidad, x.incentivo, x.neto, x.porRevisar]),
    },
    {
      nombre: 'Eventos', titulo,
      encabezado: ['Fecha (hora Bolivia)', 'Evento', 'Detalle', 'Transportista', 'Misión', 'Placa', 'Tramo', 'Monto Bs', 'Estado', 'Motivo', 'Nota', 'Revisado por', 'Revisado en'],
      filas: eventos.map((e): Celda[] => [fechaHora(e.fecha), NOMBRE_EVENTO[e.tipo], detalleEvento(e), e.transportista, e.mision_codigo, e.placa, e.tramo, e.monto,
        NOMBRE_ESTADO_EVENTO[e.estado], e.motivo ? NOMBRE_MOTIVO[e.motivo] : null, e.nota, e.revisado_por, fechaHora(e.revisado_en)]),
    },
    {
      nombre: 'Reglas', titulo,
      encabezado: ['Evento', 'Cuándo cuenta', 'Monto vigente', 'Vigente desde'],
      filas: TIPOS_REGLA.map((t): Celda[] => {
        const r = reglaVigente(datos.reglas, t);
        return [NOMBRE_EVENTO[t], textoUmbral(r, t, datos.tolerancia_pct), textoRegla(r, (n) => formatoBs(n, 0)), r ? formatoFecha(r.vigente_desde) : null];
      }),
    },
  ]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="eventos-transportistas-${f.mes}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
