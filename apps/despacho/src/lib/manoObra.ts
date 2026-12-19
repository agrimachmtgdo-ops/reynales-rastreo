/**
 * J4 (jefe de turno): indicadores de mano de obra a partir de mano_obra_turnos (diseño Subframe «Jefe de turno J4 -
 * Reportes (Mano de obra)», aprobado 19-dic-2026). Puro, para poder probarlo.
 *  · HH = horas de cada persona presente (jefe incluido). Solo cuentan los turnos con personal registrado.
 *  · t = toneladas envasadas (en líneas «estimado», lo asentado en silos). Bolsas = kg ÷ 50.
 *  · Costo de mano de obra: horas × costo por hora vigente de cada categoría (solo administración y gerencia).
 */
import type { Tono } from './resumenProduccion';

export interface ParadaMotivo { motivo_id: string | null; motivo: string; minutos: number }
export interface TurnoManoObra {
  turno_id: string; fecha: string; estado: string; linea_id: string; linea: string; estimado: boolean;
  horario_id: string; horario: string; horario_orden: number; hora_inicio: string; hora_fin: string; turno_h: number;
  equipo_id: string | null; equipo: string | null; jefe: string | null; personas: number; hh: number; reemplazos: number;
  kg: number; bolsas: number; paradas_min: number; paradas: ParadaMotivo[];
  costo: number | null; costo_completo: boolean | null;
}
export interface ManoObra { ve_costo: boolean; turnos: TurnoManoObra[] }

export type Agrupar = 'turno' | 'dia' | 'semana' | 'equipo' | 'jefe';
export const AGRUPAR: { id: Agrupar; texto: string }[] = [
  { id: 'turno', texto: 'Turno' }, { id: 'dia', texto: 'Día' }, { id: 'semana', texto: 'Semana' }, { id: 'equipo', texto: 'Equipo' }, { id: 'jefe', texto: 'Jefe' },
];
export const leerAgrupar = (v: string | undefined | null): Agrupar => (AGRUPAR.some((a) => a.id === v) ? (v as Agrupar) : 'equipo');

const n = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);
const r = (v: number, d: number) => Math.round(v * 10 ** d) / 10 ** d;

/** ¿El turno entra en los indicadores? Con personal registrado y algo producido. */
export const cuenta = (t: TurnoManoObra) => n(t.personas) > 0 && n(t.hh) > 0 && n(t.kg) > 0;

/** «Mañana - SG» → «Mañana»; «HISE-Tarde» → «Tarde». */
export function horarioCorto(nombre: string | null | undefined): string {
  const s = String(nombre ?? '').split(' - ')[0]!.trim();
  return s.replace(/^HISE-/i, '') || 'Turno';
}

/** Lunes de la semana de una fecha «AAAA-MM-DD». */
export function lunes(fecha: string): string {
  const d = new Date(`${fecha}T12:00:00Z`);
  const dia = (d.getUTCDay() + 6) % 7; // lunes = 0
  return new Date(d.getTime() - dia * 86_400_000).toISOString().slice(0, 10);
}

export interface Totales {
  turnos: number; contados: number; hh: number; kg: number; t: number; bolsas: number;
  hhT: number | null; hhBolsa: number | null; minBolsa: number | null;
  costo: number | null; costoT: number | null; costoCompleto: boolean;
  turnoH: number; paradasH: number; tHoraEfectiva: number | null;
}

/** Totales de un grupo de turnos (solo los que cuentan entran en HH, t y costo). */
export function totales(turnos: TurnoManoObra[], veCosto = false): Totales {
  const c = turnos.filter(cuenta);
  const hh = r(c.reduce((s, x) => s + n(x.hh), 0), 2);
  const kg = r(c.reduce((s, x) => s + n(x.kg), 0), 1);
  const t = kg / 1000;
  const bolsas = Math.round(kg / 50);
  const turnoH = r(c.reduce((s, x) => s + n(x.turno_h), 0), 2);
  const paradasH = r(c.reduce((s, x) => s + n(x.paradas_min), 0) / 60, 2);
  const efectivas = turnoH - paradasH;
  const costo = veCosto ? r(c.reduce((s, x) => s + n(x.costo), 0), 2) : null;
  return {
    turnos: turnos.length, contados: c.length, hh, kg, t: r(t, 3), bolsas,
    hhT: t > 0 ? r(hh / t, 2) : null,
    hhBolsa: bolsas > 0 ? r(hh / bolsas, 3) : null,
    minBolsa: bolsas > 0 ? r((hh * 60) / bolsas, 1) : null,
    costo, costoT: costo !== null && t > 0 ? r(costo / t, 2) : null,
    costoCompleto: veCosto && c.length > 0 && c.every((x) => x.costo_completo === true),
    turnoH, paradasH, tHoraEfectiva: efectivas > 0 && t > 0 ? r(t / efectivas, 2) : null,
  };
}

export interface FilaGrupo extends Totales { clave: string; etiqueta: string; detalle: string | null; turnoId: string | null; horario: string | null }

/** Agrupa por turno, día, semana, equipo o jefe (los turnos sin personal van aparte, al final). */
export function agrupar(turnos: TurnoManoObra[], por: Agrupar, veCosto = false): FilaGrupo[] {
  const grupos = new Map<string, { etiqueta: string; detalle: string | null; turnos: TurnoManoObra[]; orden: string; turnoId: string | null; horario: string | null }>();
  for (const t of turnos) {
    let clave: string; let etiqueta: string; let detalle: string | null = null; let orden: string; let turnoId: string | null = null; let horario: string | null = null;
    if (por === 'turno') {
      clave = t.turno_id; etiqueta = t.fecha; horario = horarioCorto(t.horario); turnoId = t.turno_id;
      detalle = cuenta(t) ? [t.equipo ?? 'Sin equipo', t.jefe].filter(Boolean).join(' · ') + (t.reemplazos ? ' · reemplazo' : '') : null;
      orden = `${t.fecha}-${String(t.horario_orden).padStart(3, '0')}`;
    } else if (por === 'dia') {
      clave = etiqueta = orden = t.fecha;
    } else if (por === 'semana') {
      clave = orden = lunes(t.fecha); etiqueta = `Semana del ${clave}`;
    } else if (por === 'equipo') {
      clave = t.equipo_id ?? '-'; etiqueta = t.equipo ?? 'Sin equipo'; detalle = t.jefe; orden = t.equipo_id ? etiqueta : '\uffff';
    } else {
      clave = t.jefe ?? '-'; etiqueta = t.jefe ?? 'Sin jefe registrado'; orden = t.jefe ? etiqueta : '\uffff';
    }
    const g = grupos.get(clave) ?? { etiqueta, detalle, turnos: [], orden, turnoId, horario };
    if (!g.detalle && detalle) g.detalle = detalle;
    g.turnos.push(t);
    grupos.set(clave, g);
  }
  const desc = por === 'turno' || por === 'dia' || por === 'semana';
  return [...grupos.entries()]
    .sort(([, a], [, b]) => (desc ? b.orden.localeCompare(a.orden)
      : a.orden === '\uffff' ? 1 : b.orden === '\uffff' ? -1 : a.orden.localeCompare(b.orden, 'es')))
    .map(([clave, g]) => ({ clave, etiqueta: g.etiqueta, detalle: g.detalle, turnoId: g.turnoId, horario: g.horario, ...totales(g.turnos, veCosto) }));
}

export interface Celda { hhT: number | null; n: number }
export interface FilaCuadro { equipoId: string; equipo: string; jefe: string | null; personas: number | null; celdas: Record<string, Celda>; total: Celda }
export interface Cuadro {
  horarios: { id: string; nombre: string; inicio: string; fin: string; orden: number }[];
  filas: FilaCuadro[]; porHorario: Record<string, Celda>; total: Celda;
}

const celda = (ts: TurnoManoObra[]): Celda => ({ hhT: totales(ts).hhT, n: ts.filter(cuenta).length });

/** Cuadro equipo × horario de una línea (solo turnos que cuentan y con equipo). */
export function cuadro(turnos: TurnoManoObra[]): Cuadro {
  const c = turnos.filter((t) => cuenta(t) && t.equipo_id);
  const hs = new Map<string, Cuadro['horarios'][number]>();
  for (const t of c) hs.set(t.horario_id, { id: t.horario_id, nombre: horarioCorto(t.horario), inicio: t.hora_inicio, fin: t.hora_fin, orden: n(t.horario_orden) });
  const horarios = [...hs.values()].sort((a, b) => a.orden - b.orden || a.inicio.localeCompare(b.inicio));
  const eqs = new Map<string, TurnoManoObra[]>();
  for (const t of c) eqs.set(t.equipo_id!, [...(eqs.get(t.equipo_id!) ?? []), t]);
  const filas = [...eqs.entries()].map(([id, ts]) => {
    const celdas: Record<string, Celda> = {};
    for (const h of horarios) celdas[h.id] = celda(ts.filter((t) => t.horario_id === h.id));
    const veces = new Map<number, number>();
    for (const t of ts) veces.set(n(t.personas), (veces.get(n(t.personas)) ?? 0) + 1);
    const moda = [...veces.entries()].sort((a, b) => b[1] - a[1] || b[0] - a[0])[0]?.[0] ?? null;
    return { equipoId: id, equipo: ts[0]!.equipo ?? 'Equipo', jefe: ts.find((t) => t.jefe)?.jefe ?? null, personas: moda, celdas, total: celda(ts) };
  }).sort((a, b) => a.equipo.localeCompare(b.equipo, 'es'));
  const porHorario: Record<string, Celda> = {};
  for (const h of horarios) porHorario[h.id] = celda(c.filter((t) => t.horario_id === h.id));
  return { horarios, filas, porHorario, total: celda(c) };
}

/** Con menos de 2 turnos la comparación no es confiable (se muestra en gris). */
export const POCOS = 2;

/** Lo que se lee el lunes: mejor equipo, mejor horario y la combinación a revisar (con al menos 2 turnos). */
export function lecturaSemana(q: Cuadro): { mejorEquipo: { nombre: string; hhT: number } | null; mejorHorario: { nombre: string; hhT: number } | null; revisar: { nombre: string; hhT: number } | null } {
  const conDatos = <T extends { celda: Celda }>(xs: T[]) => xs.filter((x) => x.celda.hhT !== null && x.celda.n >= POCOS);
  const eq = conDatos(q.filas.map((f) => ({ nombre: f.equipo, celda: f.total }))).sort((a, b) => a.celda.hhT! - b.celda.hhT!);
  const ho = conDatos(q.horarios.map((h) => ({ nombre: h.nombre, celda: q.porHorario[h.id]! }))).sort((a, b) => a.celda.hhT! - b.celda.hhT!);
  const cel = conDatos(q.filas.flatMap((f) => q.horarios.map((h) => ({ nombre: `${f.equipo} en la ${h.nombre}`, celda: f.celdas[h.id]! })))).sort((a, b) => b.celda.hhT! - a.celda.hhT!);
  const x = (v: { nombre: string; celda: Celda } | undefined) => (v ? { nombre: v.nombre, hhT: v.celda.hhT! } : null);
  return { mejorEquipo: eq.length > 1 ? x(eq[0]) : null, mejorHorario: ho.length > 1 ? x(ho[0]) : null, revisar: cel.length > 1 ? x(cel[0]) : null };
}

/** Horas-hombre perdidas en paradas por motivo: minutos × personas presentes del turno. */
export function hhParadas(turnos: TurnoManoObra[]): { filas: { motivo: string; hh: number; minutos: number }[]; total: number; pctDeHh: number | null } {
  const m = new Map<string, { motivo: string; hh: number; minutos: number }>();
  const c = turnos.filter(cuenta);
  for (const t of c) {
    for (const p of t.paradas ?? []) {
      const k = p.motivo_id ?? p.motivo;
      const x = m.get(k) ?? { motivo: p.motivo, hh: 0, minutos: 0 };
      x.hh += (n(p.minutos) * n(t.personas)) / 60;
      x.minutos += n(p.minutos);
      m.set(k, x);
    }
  }
  const filas = [...m.values()].map((x) => ({ ...x, hh: r(x.hh, 1) })).filter((x) => x.hh > 0).sort((a, b) => b.hh - a.hh);
  const total = r(filas.reduce((s, x) => s + x.hh, 0), 1);
  const hh = c.reduce((s, x) => s + n(x.hh), 0);
  return { filas, total, pctDeHh: hh > 0 ? Math.round((total * 1000) / hh) / 10 : null };
}

/** Semáforo de HH/t (menos es mejor): bien hasta la meta, atención hasta 10 % arriba, bajo más arriba. Sin meta: neutro. */
export function tonoHhT(hhT: number | null, meta: number | null | undefined): Tono {
  if (hhT === null || meta === null || meta === undefined || !(meta > 0)) return 'neutro';
  if (hhT <= meta) return 'bien';
  if (hhT <= meta * 1.1) return 'atencion';
  return 'bajo';
}

export const decimal = (v: number | null | undefined, d = 2) =>
  v === null || v === undefined ? '—' : v.toLocaleString('es-BO', { minimumFractionDigits: d, maximumFractionDigits: d });
export const bs = (v: number | null | undefined) => (v === null || v === undefined ? '—' : `Bs ${decimal(v, 2)}`);
