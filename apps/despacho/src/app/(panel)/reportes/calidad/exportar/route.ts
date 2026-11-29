import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCalidadCarga } from '@/lib/calidadCargaServidor';
import { analizarCamion } from '@/lib/calidadCarga';
import { leerFiltros } from '@/lib/reportes';
import { fechaHoraBolivia } from '@/lib/programa';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n === null || n === undefined ? '' : (Math.round(n * 100) / 100).toString().replace('.', ','));
const fh = (ts: string | null) => (ts ? fechaHoraBolivia(ts) : '');

/** Exporta la calidad de carga: un renglón por camión que salió de fábrica en el período. */
export async function GET(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (permisos.soloClientesPropios) return new Response('Sin permiso.', { status: 403 });
  const u = new URL(peticion.url).searchParams;
  const filtros = leerFiltros(Object.fromEntries(u.entries()));
  const datos = await cargarCalidadCarga(filtros.desde, filtros.hasta);
  if (datos.error) return new Response(`No se pudo exportar: ${datos.error}`, { status: 500 });
  const encabezado = [
    'Misión', 'Cliente', 'Transportista', 'Placa', 'Salida de fábrica', 'Llegada a fábrica', 'Inicio de carga', 'Cierre de carga',
    'Espera (h)', 'Carga (h)', 'Inspecciones', 'Rechazos', 'Sin inspección aprobada', 'Precinto', 'Sin precinto', 'Kg lotes', 'Sin lotes',
    'TN balanza', 'Diferencia lotes − balanza (kg)', 'Diferencia (%)', 'Fuera de tolerancia', 'Liberado por el administrador', 'Motivo de la liberación',
  ];
  const lineas = datos.camiones
    .filter((c) => !filtros.transportista || c.transportista_id === filtros.transportista)
    .map((c) => {
      const a = analizarCamion(c, datos.toleranciaLotes);
      return [
        c.mision, c.cliente, c.transportista, c.placa, fh(c.salida), fh(c.llegada_fabrica), fh(c.inicio_carga), fh(c.fin_carga),
        num(a.espera), num(a.carga), c.inspecciones.length, c.inspecciones.filter((i) => i.resultado === 'rechazado').length,
        a.sinInspeccion ? 'Sí' : 'No', c.precinto ?? '', a.sinPrecinto ? 'Sí' : 'No', num(c.kg_lotes), a.sinLotes ? 'Sí' : 'No',
        num(c.toneladas_cargadas), num(a.lotesBalanza?.difKg), num(a.lotesBalanza?.pct), a.lotesBalanza ? (a.lotesBalanza.fuera ? 'Sí' : 'No') : '',
        a.liberado ? fh(c.liberado_en) : '', c.liberado_motivo ?? '',
      ].map(celda).join(';');
    });
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="calidad-carga-${filtros.desde}-a-${filtros.hasta}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}
