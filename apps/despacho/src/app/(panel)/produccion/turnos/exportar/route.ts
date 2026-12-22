import { descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { consultarPermisos } from '@/lib/permisosServidor';
import { horaBolivia, horarioTurnoTexto } from '@/lib/turnos';
import { cargarTurnos, leerFiltros, totalesTurnos } from '@/lib/turnosLista';
import { empresaPublica } from '@/lib/empresa';

export const dynamic = 'force-dynamic';

const t1 = (kg: number) => Math.round(kg / 100) / 10;

/** Turnos v3: la lista de turnos en Excel, con los mismos filtros de la pantalla (todas las páginas). */
async function generar(req: Request) {
  const sp = Object.fromEntries(new URL(req.url).searchParams.entries());
  const f = leerFiltros(sp);
  const { data: permisos } = await consultarPermisos();
  if (!permisos.operaPlanta && !permisos.veBalance && !permisos.apruebaTurnos) return new Response('Sin permiso.', { status: 403 });
  const lista = await cargarTurnos(f);
  if (lista.error) return new Response(`No se pudo exportar: ${lista.error}`, { status: 500 });
  const tot = totalesTurnos(lista.filas);
  const ESTADO: Record<string, string> = { abierto: 'Abierto', vencido: 'Vencido sin cerrar', por_aprobar: 'Por aprobar', en_correccion: 'En corrección', aprobado: 'Aprobado' };
  const estadoTexto = (e: string) => ESTADO[e] ?? e;
  const libro = libroXlsx([{
    nombre: 'Turnos',
    titulo: [`${(await empresaPublica()).nombre_corto} · Turnos de planta`, `Del ${f.desde} al ${f.hasta} (y los abiertos) · tolerancia ±${lista.limites.toleranciaPct} %`],
    encabezado: ['Fecha', 'Línea', 'Turno', 'Abrió', 'Cerró', 'Jefe', 'Presentación', 'Lotes', 'Productos', 'Entró (kg)', 'Envasado (t)', 'Sacos', 'Big bags',
      'Merma pérdida (kg)', 'Merma % de lo que entró', 'HIS-EXT (kg)', 'HIS-EXT % de lo que entró', 'Reproceso (kg)', 'Paradas (min)', 'Diferencia %', 'Fuera de tolerancia', 'Estado', 'Aprobó', 'Motivo de aprobación'],
    anchos: [11, 18, 12, 8, 8, 16, 24, 22, 22, 11, 11, 8, 8, 12, 11, 11, 11, 11, 11, 11, 10, 18, 16, 30],
    filas: [
      ...lista.filas.map((x) => [
        x.t.fecha, x.t.linea?.nombre ?? '', [x.t.turno?.nombre, horarioTurnoTexto(x.t) ? `(${horarioTurnoTexto(x.t)})` : ''].filter(Boolean).join(' '), horaBolivia(x.t.abierto_en), horaBolivia(x.t.cerrado_en), x.t.jefe_apertura?.nombre ?? '',
        x.presentaciones.join(' / '), x.lotes.join(', '), x.productos.join(', '),
        Math.round(x.r.soyaKg + x.r.subproductoKg + x.r.aditivosKg), t1(x.r.envasadoKg), x.r.sacos, x.r.bigBags,
        Math.round(x.r.descarteKg), x.mermaPct ?? '', Math.round(x.r.hisExtKg), x.hisExtPct ?? '', Math.round(x.r.reprocesoKg), x.r.paradaMin, x.diferenciaPct ?? (x.sinDatos ? 'Sin datos' : 'Al cerrar'),
        x.fuera ? 'Sí' : '', x.estado === 'aprobado' && x.t.motivo_aprobacion ? 'Aprobado con motivo' : estadoTexto(x.estado),
        x.t.aprobador?.nombre ?? '', x.t.motivo_aprobacion ?? '',
      ]),
      [`Totales (${lista.total} turnos)`, '', '', '', '', '', '', '', '', '', t1(tot.envasadoKg), tot.sacos, tot.bigBags, Math.round(tot.mermaKg), tot.mermaPct ?? '', Math.round(tot.hisExtKg), tot.hisExtPct ?? '', '', tot.paradaMin],
    ],
  }]);
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="turnos-${f.desde}-al-${f.hasta}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
