import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { cargarCalidadCarga } from '@/lib/calidadCargaServidor';
import { analizarCamion } from '@/lib/calidadCarga';
import { leerFiltros } from '@/lib/reportes';
import { fechaHoraBolivia } from '@/lib/programa';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { cargarExtrasAlmacen } from '@/lib/almacenIndicadoresServidor';
import { ALERTAS_ALMACEN, puertaAPuerta, salioATiempo, turnoDe } from '@/lib/almacenIndicadores';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n === null || n === undefined ? '' : (Math.round(n * 100) / 100).toString().replace('.', ','));
const fh = (ts: string | null) => (ts ? fechaHoraBolivia(ts) : '');

/** Exporta el reporte de almacén: un renglón por camión que salió de fábrica en el período. */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (permisos.soloClientesPropios) return new Response('Sin permiso.', { status: 403 });
  const u = new URL(peticion.url).searchParams;
  const filtros = leerFiltros(Object.fromEntries(u.entries()));
  const [datos, extras] = await Promise.all([
    cargarCalidadCarga(filtros.desde, filtros.hasta),
    cargarExtrasAlmacen(supabase, filtros.desde, filtros.hasta, hoyBolivia()),
  ]);
  if (datos.error) return new Response(`No se pudo exportar: ${datos.error}`, { status: 500 });
  const encabezado = [
    'Misión', 'Cliente', 'Transportista', 'Placa', 'Salida de fábrica', 'Llegada a fábrica', 'Inicio de carga', 'Cierre de carga',
    'Espera (h)', 'Carga (h)', 'Inspecciones', 'Rechazos', 'Sin inspección aprobada', 'Precinto', 'Sin precinto', 'Kg lotes', 'Sin lotes',
    'TN balanza', 'Diferencia lotes − balanza (kg)', 'Diferencia (%)', 'Fuera de tolerancia', 'Liberado por el administrador', 'Motivo de la liberación',
    'Fecha programada', 'Salió a tiempo', 'Puerta a puerta (h)', 'Día de trabajo', 'Turno', 'Alertas de carga y seguridad',
  ];
  const textoMotivo = (m: string) => ALERTAS_ALMACEN.find((x) => x.motivo === m)?.texto ?? m;
  const lineas = datos.camiones
    .filter((c) => !filtros.transportista || c.transportista_id === filtros.transportista)
    .map((c) => {
      const a = analizarCamion(c, datos.toleranciaLotes);
      const aTiempo = salioATiempo({ salida: c.salida, fecha_programada: c.fecha_programada ?? null });
      const turno = turnoDe(c.fin_carga ?? c.salida, extras.turnos);
      const alertas = extras.alertas.filter((x) => x.asignacion_id === c.id).map((x) => textoMotivo(x.motivo));
      return [
        c.mision, c.cliente, c.transportista, c.placa, fh(c.salida), fh(c.llegada_fabrica), fh(c.inicio_carga), fh(c.fin_carga),
        num(a.espera), num(a.carga), c.inspecciones.length, c.inspecciones.filter((i) => i.resultado === 'rechazado').length,
        a.sinInspeccion ? 'Sí' : 'No', c.precinto ?? '', a.sinPrecinto ? 'Sí' : 'No', num(c.kg_lotes), a.sinLotes ? 'Sí' : 'No',
        num(c.toneladas_cargadas), num(a.lotesBalanza?.difKg), num(a.lotesBalanza?.pct), a.lotesBalanza ? (a.lotesBalanza.fuera ? 'Sí' : 'No') : '',
        a.liberado ? fh(c.liberado_en) : '', c.liberado_motivo ?? '',
        c.fecha_programada ?? '', aTiempo === null ? '' : aTiempo ? 'Sí' : 'No', num(puertaAPuerta(c)),
        turno.fecha, turno.turno === 'dia' ? 'Día' : 'Noche', alertas.join(', '),
      ].map(celda).join(';');
    });
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="almacen-${filtros.desde}-a-${filtros.hasta}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
