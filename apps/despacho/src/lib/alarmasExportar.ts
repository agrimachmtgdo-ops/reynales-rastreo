import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { libroXlsx } from '@/lib/xlsx';
import { formatoHora } from '@/lib/tipos';
import { nombreUsuario } from '@/lib/recepcionesReportesServidor';
import {
  ESTADO_TEXTO, NIVEL_ORIGEN_TEXTO, calcularTiempos, leerFiltrosTiempos, nombreArea, periodoAnterior, type FilaTiempo,
} from './alarmasTiempos';
import { cargarTiempos } from './alarmasTiemposServidor';
import { periodoPdf } from './pdf/AlarmasPdf';
import { empresaPublica } from './empresa';

/** Datos del Excel y el PDF de Tiempo de respuesta, con los filtros de la pantalla. */
export async function datosTiemposAlarmas(url: string) {
  const sp = new URL(url).searchParams;
  const f = leerFiltrosTiempos(Object.fromEntries(sp.entries()), hoyBolivia());
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePendientes) return { ok: false as const, respuesta: new Response('Solo gerencia o administración.', { status: 403 }) };
  const [{ filas, anteriores, avisos, error }, autor] = await Promise.all([cargarTiempos(supabase, f), nombreUsuario(supabase)]);
  if (error) return { ok: false as const, respuesta: new Response(`No se pudo leer: ${error}`, { status: 500 }) };
  const ant = periodoAnterior(f);
  return {
    ok: true as const, f, filas, avisos, autor,
    t: calcularTiempos(filas),
    previo: { texto: periodoPdf(ant), mediana: calcularTiempos(anteriores).mediana },
    filtros: `Período ${periodoPdf(f)} · ${f.area ?? 'Todas las áreas'}`,
    emitido: formatoHora(new Date().toISOString()),
    empresa: (await empresaPublica()).nombre_corto,
  };
}

const r1 = (n: number | null) => (n == null ? null : Math.round(Number(n) * 10) / 10);
const pct = (p: number | null) => (p == null ? null : Math.round(p * 1000) / 10);

/** Libro con hoja «Resumen» (cifras y áreas) y «Alarmas» (una fila por alarma). */
export function libroTiemposAlarmas(d: Extract<Awaited<ReturnType<typeof datosTiemposAlarmas>>, { ok: true }>): Buffer {
  const { t } = d;
  const titulo = [`${d.empresa} · Tiempo de respuesta por área`, d.filtros, `Emitido ${d.emitido} por ${d.autor} · minutos en horario laboral`];
  const resumen = [
    ['Resueltas a tiempo (%)', pct(t.pct)], ['Meta (mínimo %)', d.avisos?.meta ?? 90],
    ['Alarmas del equipo evaluadas', t.evaluadas], ['A tiempo', t.aTiempo],
    ['Tiempo típico de resolución (min, mediana)', r1(t.mediana)], [`Tiempo típico período anterior (${d.previo.texto})`, r1(d.previo.mediana)],
    ['Escalaron a gerencia', t.escaladas], ['Escaladas (% de las del equipo)', pct(t.pctEscaladas)],
    ['Urgentes', t.urgentes], ['Urgentes: minutos hasta tomarla (mediana, reloj)', r1(t.medianaUrgentes)],
    ['Por decidir (gerencia)', t.usted.alarmas], ['Por decidir: minutos hasta resolver (mediana)', r1(t.usted.mediana)],
    ['Celulares con avisos', d.avisos?.suscripciones ?? null], ['Avisos enviados en el período', d.avisos?.enviados ?? null],
    [],
    ['Área', 'Alarmas', 'Tiempo típico (min)', 'Plazo típico (min)', 'Evaluadas', 'A tiempo', 'A tiempo (%)', 'Escalaron'],
    ...t.areas.map((a) => [a.area, a.alarmas, r1(a.mediana), a.plazo, a.evaluadas, a.aTiempo, pct(a.pct), a.escalaron]),
  ];
  const detalle = d.filas.map((r: FilaTiempo) => [
    formatoHora(r.creada_en), nombreArea(r.area), r.nombre, r.titulo, NIVEL_ORIGEN_TEXTO[r.nivel_origen] ?? r.nivel_origen,
    ESTADO_TEXTO[r.estado] ?? r.estado, r.tomada_en ? formatoHora(r.tomada_en) : null, r.resuelta_en ? formatoHora(r.resuelta_en) : null,
    r.escalada_en ? formatoHora(r.escalada_en) : null, r.plazo_min, r1(r.min_laborales), r1(r.min_toma),
    r.a_tiempo == null ? null : r.a_tiempo ? 'Sí' : 'No',
  ]);
  return libroXlsx([
    { nombre: 'Resumen', titulo, encabezado: ['Indicador', 'Valor'], filas: resumen, anchos: [46, 14, 18, 18, 11, 10, 12, 11] },
    {
      nombre: 'Alarmas', titulo,
      encabezado: ['Creada', 'Área', 'Tipo', 'Alarma', 'Origen', 'Estado', 'Tomada', 'Resuelta', 'Escaló', 'Plazo (min)', 'Min. laborales', 'Min. hasta tomarla', 'A tiempo'],
      filas: detalle, anchos: [16, 14, 30, 44, 12, 12, 16, 16, 16, 10, 12, 14, 9],
    },
  ]);
}
