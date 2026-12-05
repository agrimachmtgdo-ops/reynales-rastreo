/**
 * Centro de alarmas E3 · Tiempo de respuesta por área: un solo cálculo para la pantalla, el Excel, el PDF
 * y la tarjeta del mes en «Pendientes».
 *
 * Reglas (diseño aprobado 2026-12-05):
 *  - «Del equipo» = alarmas que nacen en «Resumen» y tienen plazo (Catálogos → Alarmas). A tiempo = resueltas
 *    dentro del plazo en minutos laborales (lo calcula la base: alarmas_tiempos_detalle). Las abiertas que ya
 *    pasaron su plazo cuentan como fuera de plazo; las abiertas dentro del plazo todavía no se evalúan.
 *  - Tiempo típico = mediana de minutos laborales hasta resolverse.
 *  - «Usted (por decidir)» no tiene plazo: se muestra cuánto tardó gerencia.
 *  - Urgentes: mediana de minutos reales (24 h) hasta que alguien la toma (o se resuelve).
 */
// Sin importaciones con valor: las pruebas (node --test) cargan este archivo tal cual.

/** Igual que AREAS en lib/alarmas.ts (una prueba lo verifica). */
export const AREAS_TIEMPOS: Record<string, string> = {
  misiones: 'Logística', comercial: 'Comercial', precios: 'Comercial', almacen: 'Almacén',
  produccion: 'Producción', administracion: 'Administración',
};
const AREAS = AREAS_TIEMPOS;
const sumarDias = (dia: string, n: number) => new Date(Date.parse(`${dia}T00:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);
const diasEntre = (desde: string, hasta: string) => Math.round((Date.parse(`${hasta}T00:00:00Z`) - Date.parse(`${desde}T00:00:00Z`)) / 86_400_000) + 1;
function lunesDe(dia: string): string {
  const d = new Date(`${dia}T00:00:00Z`).getUTCDay();
  return sumarDias(dia, -((d + 6) % 7));
}

export interface FilaTiempo {
  id: string;
  tipo: string;
  nombre: string;
  area: string;
  nivel: string;
  nivel_origen: string;
  titulo: string;
  estado: string;
  creada_en: string;
  tomada_en: string | null;
  resuelta_en: string | null;
  resuelta_como: string | null;
  escalada_en: string | null;
  plazo_min: number | null;
  min_laborales: number | null;
  min_toma: number | null;
  a_tiempo: boolean | null;
}

export interface AvisosResumen {
  suscripciones: number;
  enviados: number;
  silencio: { desde: string; hasta: string };
  meta: number;
}

export interface FiltrosTiempos { desde: string; hasta: string; area: string | null }

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
/** Áreas como las ve el gerente (precios va con Comercial). */
export const AREAS_REPORTE = [...new Set(Object.values(AREAS))];

/** Lee los filtros de la URL. Por defecto: este mes hasta hoy, todas las áreas. Máximo 400 días. */
export function leerFiltrosTiempos(p: Record<string, string | string[] | undefined>, hoy: string): FiltrosTiempos {
  const uno = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v);
  let desde = FECHA.test(uno(p.desde) ?? '') ? uno(p.desde)! : `${hoy.slice(0, 7)}-01`;
  let hasta = FECHA.test(uno(p.hasta) ?? '') ? uno(p.hasta)! : hoy;
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  if (hasta > hoy) hasta = hoy;
  if (desde > hasta) desde = hasta;
  if (diasEntre(desde, hasta) > 400) desde = sumarDias(hasta, -399);
  const area = uno(p.area);
  return { desde, hasta, area: area && AREAS_REPORTE.includes(area) ? area : null };
}

export const consultaTiempos = (f: FiltrosTiempos, cambio: Partial<FiltrosTiempos> = {}) => {
  const x = { ...f, ...cambio };
  const q = new URLSearchParams({ desde: x.desde, hasta: x.hasta });
  if (x.area) q.set('area', x.area);
  return q.toString();
};

/** Atajos del diseño: esta semana, este mes, mes anterior, últimos 30 días. */
export function atajosTiempos(hoy: string): { id: string; texto: string; desde: string; hasta: string }[] {
  const mes = hoy.slice(0, 7);
  const [a, m] = mes.split('-').map(Number) as [number, number];
  return [
    { id: 'semana', texto: 'Esta semana', desde: lunesDe(hoy), hasta: hoy },
    { id: 'mes', texto: 'Este mes', desde: `${mes}-01`, hasta: hoy },
    { id: 'anterior', texto: 'Mes anterior', desde: new Date(Date.UTC(a, m - 2, 1)).toISOString().slice(0, 10), hasta: sumarDias(`${mes}-01`, -1) },
    { id: '30', texto: 'Últimos 30 días', desde: sumarDias(hoy, -29), hasta: hoy },
  ];
}

/** Período anterior de la misma duración (para comparar el tiempo típico). */
export function periodoAnterior(f: FiltrosTiempos): { desde: string; hasta: string } {
  const dias = diasEntre(f.desde, f.hasta);
  // Mes completo → mes anterior completo.
  const [a, m] = f.desde.split('-').map(Number) as [number, number];
  const finMes = new Date(Date.UTC(a, m, 0)).toISOString().slice(0, 10);
  if (f.desde.endsWith('-01') && f.hasta === finMes) {
    return { desde: new Date(Date.UTC(a, m - 2, 1)).toISOString().slice(0, 10), hasta: sumarDias(f.desde, -1) };
  }
  return { desde: sumarDias(f.desde, -dias), hasta: sumarDias(f.desde, -1) };
}

export const nombreArea = (a: string) => AREAS[a] ?? a;

export function mediana(valores: number[]): number | null {
  if (!valores.length) return null;
  const v = [...valores].sort((x, y) => x - y);
  const m = Math.floor(v.length / 2);
  return v.length % 2 ? v[m]! : (v[m - 1]! + v[m]!) / 2;
}

const resueltaDeVerdad = (r: FilaTiempo) => r.estado === 'resuelta' && r.resuelta_como !== 'tipo_apagado' && r.min_laborales != null;
export const delEquipo = (r: FilaTiempo) => r.nivel_origen === 'resumen' && r.plazo_min != null && r.resuelta_como !== 'tipo_apagado';

export interface FilaArea {
  area: string;
  alarmas: number;
  mediana: number | null;
  plazo: number | null;
  evaluadas: number;
  aTiempo: number;
  pct: number | null;
  escalaron: number;
}

export interface Tiempos {
  total: number;
  equipo: number;
  evaluadas: number;
  aTiempo: number;
  pct: number | null;
  mediana: number | null;
  escaladas: number;
  pctEscaladas: number | null;
  urgentes: number;
  medianaUrgentes: number | null;
  areas: FilaArea[];
  usted: { alarmas: number; mediana: number | null; abiertas: number };
  repetidas: { nombre: string; cantidad: number }[];
}

/** Filtra por área (nombre como lo ve el gerente). */
export const filtrarArea = (filas: FilaTiempo[], area: string | null) => (area ? filas.filter((r) => nombreArea(r.area) === area) : filas);

export function calcularTiempos(filas: FilaTiempo[]): Tiempos {
  const equipo = filas.filter(delEquipo);
  const evaluadas = equipo.filter((r) => r.a_tiempo != null);
  const aTiempo = evaluadas.filter((r) => r.a_tiempo).length;
  const escaladas = filas.filter((r) => r.escalada_en != null).length;
  const urg = filas.filter((r) => r.nivel_origen === 'urgente');
  const decidir = filas.filter((r) => r.nivel_origen === 'decidir');

  const grupos = new Map<string, FilaTiempo[]>();
  for (const r of equipo) {
    const a = nombreArea(r.area);
    grupos.set(a, [...(grupos.get(a) ?? []), r]);
  }
  const areas: FilaArea[] = [...grupos.entries()].map(([area, lista]) => {
    const ev = lista.filter((r) => r.a_tiempo != null);
    const ok = ev.filter((r) => r.a_tiempo).length;
    return {
      area,
      alarmas: lista.length,
      mediana: mediana(lista.filter(resueltaDeVerdad).map((r) => Number(r.min_laborales))),
      plazo: mediana(lista.map((r) => Number(r.plazo_min))),
      evaluadas: ev.length,
      aTiempo: ok,
      pct: ev.length ? ok / ev.length : null,
      escalaron: lista.filter((r) => r.escalada_en != null).length,
    };
  }).sort((a, b) => b.escalaron - a.escalaron || b.alarmas - a.alarmas || a.area.localeCompare(b.area));

  const cuenta = new Map<string, number>();
  for (const r of filas) cuenta.set(r.nombre, (cuenta.get(r.nombre) ?? 0) + 1);
  const repetidas = [...cuenta.entries()].map(([nombre, cantidad]) => ({ nombre, cantidad }))
    .sort((a, b) => b.cantidad - a.cantidad || a.nombre.localeCompare(b.nombre)).slice(0, 5);

  return {
    total: filas.length,
    equipo: equipo.length,
    evaluadas: evaluadas.length,
    aTiempo,
    pct: evaluadas.length ? aTiempo / evaluadas.length : null,
    mediana: mediana(equipo.filter(resueltaDeVerdad).map((r) => Number(r.min_laborales))),
    escaladas,
    pctEscaladas: equipo.length ? escaladas / equipo.length : null,
    urgentes: urg.length,
    medianaUrgentes: mediana(urg.filter((r) => r.min_toma != null).map((r) => Number(r.min_toma))),
    areas,
    usted: {
      alarmas: decidir.length,
      mediana: mediana(decidir.filter(resueltaDeVerdad).map((r) => Number(r.min_laborales))),
      abiertas: decidir.filter((r) => r.estado !== 'resuelta').length,
    },
    repetidas,
  };
}

/** «48 min», «1 h 05 min», «2 h». */
export function duracion(min: number | null | undefined): string {
  if (min == null) return '—';
  const t = Math.round(min);
  if (t < 60) return `${t} min`;
  const h = Math.floor(t / 60);
  const m = t % 60;
  return m ? `${h} h ${String(m).padStart(2, '0')} min` : `${h} h`;
}

export const porcentaje = (p: number | null) => (p == null ? '—' : `${Math.round(p * 100)} %`);

/** «Meta ≥ 90 % · 4 puntos debajo» / «Cumple la meta». */
export function textoMeta(pct: number | null, meta: number): string {
  if (pct == null) return `Meta ≥ ${meta} % · sin datos todavía`;
  const dif = Math.round(pct * 100) - meta;
  if (dif >= 0) return `Meta ≥ ${meta} % · cumple`;
  return `Meta ≥ ${meta} % · ${-dif} punto${dif === -1 ? '' : 's'} debajo`;
}

/** Texto del período: «01/11/2026 → 30/11/2026». */
export const fechaCorta = (f: string) => f.split('-').reverse().join('/');
export const textoPeriodoTiempos = (f: { desde: string; hasta: string }) =>
  f.desde === f.hasta ? fechaCorta(f.desde) : `${fechaCorta(f.desde)} → ${fechaCorta(f.hasta)}`;

export const ESTADO_TEXTO: Record<string, string> = { abierta: 'Abierta', en_atencion: 'En atención', pospuesta: 'Pospuesta', resuelta: 'Resuelta' };
export const NIVEL_ORIGEN_TEXTO: Record<string, string> = { urgente: 'Urgente', decidir: 'Por decidir', resumen: 'Del equipo', escalada: 'Escalada' };
