/**
 * Reportes de producción (plan v2, P3): tipos de turnos_produccion() y paradas_produccion() y los cálculos de las
 * pestañas Producción, Disponibilidad y paradas, y Rendimiento y mermas. Todo puro, para poder probarlo.
 */
import type { ResumenLinea } from './resumenProduccion';

export type PestanaReporte = 'produccion' | 'paradas' | 'rendimiento' | 'silos' | 'conciliacion' | 'manoobra';
export type TipoParada = 'planificada' | 'no_planificada' | 'externa';

export interface ProductoTurno { producto: string; presentacion: string | null; kg: number; unidades: number }

export interface TurnoProduccion {
  id: string; fecha: string; estado: string; linea_id: string; linea: string; codigo: string | null; estimado: boolean;
  turno: string | null; envasado_kg: number; envasado_unidades: number; llenado_kg: number; aditivos_kg: number;
  productos: ProductoTurno[]; horario_h: number; marcha_h: number | null; fuente: 'horometro' | 'manual' | 'mixta' | 'horario' | 'desconocido';
  disponibilidad_pct: number | null; parada_min: number;
}

export interface ParadaProduccion {
  id: string; turno_id: string; fecha: string; turno: string | null; estado_turno: string; linea_id: string; linea: string;
  motivo_id: string | null; motivo: string; categoria: string | null; tipo: TipoParada;
  equipo_id: string | null; equipo: string | null; inicio: string | null; fin: string | null; abierta: boolean;
  minutos: number; nota: string | null;
}

export const CATEGORIAS: Record<string, string> = {
  mecanica: 'Mecánica', electrica: 'Eléctrica', operacion: 'Operación', materiales: 'Materiales', limpieza: 'Limpieza', externa: 'Externa',
};
export const TIPOS_PARADA: Record<TipoParada, string> = { no_planificada: 'No planificada', externa: 'Externa', planificada: 'Planificada' };

export function leerPestana(v: string | undefined): PestanaReporte {
  return v === 'paradas' || v === 'rendimiento' || v === 'silos' || v === 'conciliacion' || v === 'manoobra' ? v : 'produccion';
}

const n = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);
const r1 = (v: number) => Math.round(v * 10) / 10;

/** Una falla cuenta para MTBF/MTTR: mecánica o eléctrica y no planificada. */
export const esFalla = (p: Pick<ParadaProduccion, 'categoria' | 'tipo'>) =>
  (p.categoria === 'mecanica' || p.categoria === 'electrica') && p.tipo !== 'planificada';

/** ¿El equipo es obligatorio al registrar esta parada? (misma regla que el disparador de la base). */
export function equipoObligatorio(categoria: string | null | undefined, tipo: string, lineaConEquipos: boolean): boolean {
  return lineaConEquipos && tipo !== 'planificada' && (categoria === 'mecanica' || categoria === 'electrica');
}

/* ---------- Pestaña Producción ---------- */

export interface TotalesTurnos {
  turnos: number; aprobados: number; envasadoKg: number; unidades: number; llenadoKg: number;
  horarioH: number; marchaH: number; kgPorHora: number | null; dudosos: number; disponibilidadPct: number | null; paradaMin: number;
}

export function totalesTurnos(turnos: TurnoProduccion[]): TotalesTurnos {
  const t = turnos.reduce((a, x) => ({
    turnos: a.turnos + 1, aprobados: a.aprobados + (x.estado === 'aprobado' ? 1 : 0),
    envasadoKg: a.envasadoKg + n(x.envasado_kg), unidades: a.unidades + n(x.envasado_unidades), llenadoKg: a.llenadoKg + n(x.llenado_kg),
    horarioH: a.horarioH + n(x.horario_h), marchaH: a.marchaH + n(x.marcha_h), paradaMin: a.paradaMin + n(x.parada_min),
  }), { turnos: 0, aprobados: 0, envasadoKg: 0, unidades: 0, llenadoKg: 0, horarioH: 0, marchaH: 0, paradaMin: 0 });
  // kg/h sin los turnos de menos de 1 h de marcha (envasado atrasado): inflan la velocidad.
  const validos = turnos.filter((x) => !kgHoraDudoso(x));
  const kgV = validos.reduce((s, x) => s + n(x.envasado_kg), 0);
  const hV = validos.reduce((s, x) => s + n(x.marcha_h), 0);
  return {
    ...t,
    kgPorHora: hV > 0 ? Math.round(kgV / hV) : null,
    dudosos: turnos.length - validos.length,
    disponibilidadPct: t.horarioH > 0 ? r1((t.marchaH / t.horarioH) * 100) : null,
  };
}

/** kg por hora de marcha de un turno (lo envasado; en harina, lo estimado a silos si no envasó). */
export function kgPorHora(t: Pick<TurnoProduccion, 'envasado_kg' | 'llenado_kg' | 'marcha_h' | 'estimado'>): number | null {
  const kgT = n(t.envasado_kg) || (t.estimado ? n(t.llenado_kg) : 0);
  return n(t.marcha_h) > 0 && kgT > 0 ? Math.round(kgT / n(t.marcha_h)) : null;
}

export interface FilaProducto { producto: string; presentacion: string | null; kg: number; unidades: number; pct: number }

export function porProducto(turnos: TurnoProduccion[]): FilaProducto[] {
  const m = new Map<string, FilaProducto>();
  for (const t of turnos) for (const p of t.productos ?? []) {
    const k = `${p.producto}|${p.presentacion ?? ''}`;
    const x = m.get(k) ?? { producto: p.producto, presentacion: p.presentacion, kg: 0, unidades: 0, pct: 0 };
    x.kg += n(p.kg); x.unidades += n(p.unidades);
    m.set(k, x);
  }
  const filas = [...m.values()].sort((a, b) => b.kg - a.kg);
  const total = filas.reduce((s, f) => s + f.kg, 0);
  return filas.map((f) => ({ ...f, pct: total > 0 ? r1((f.kg / total) * 100) : 0 }));
}

export interface BarraDia { fecha: string; kg: number; provisional: boolean }

/** Envasado por día (lo más antiguo primero, para las barras). Provisional = algún turno sin aprobar. */
export function envasadoPorDia(turnos: TurnoProduccion[]): BarraDia[] {
  const m = new Map<string, BarraDia>();
  for (const t of turnos) {
    const x = m.get(t.fecha) ?? { fecha: t.fecha, kg: 0, provisional: false };
    x.kg += n(t.envasado_kg); x.provisional ||= t.estado !== 'aprobado';
    m.set(t.fecha, x);
  }
  return [...m.values()].sort((a, b) => a.fecha.localeCompare(b.fecha));
}

/* ---------- Pestaña Disponibilidad y paradas ---------- */

export interface FilaPareto { motivo: string; categoria: string | null; tipo: TipoParada; minutos: number; veces: number; pct: number; acumuladoPct: number }

/** Pareto por motivo: de más a menos minutos, con % acumulado. */
export function paretoParadas(paradas: ParadaProduccion[]): FilaPareto[] {
  const m = new Map<string, { motivo: string; categoria: string | null; tipos: Map<TipoParada, number>; minutos: number; veces: number }>();
  for (const p of paradas) {
    const x = m.get(p.motivo) ?? { motivo: p.motivo, categoria: p.categoria, tipos: new Map(), minutos: 0, veces: 0 };
    x.minutos += n(p.minutos); x.veces += 1;
    x.tipos.set(p.tipo, (x.tipos.get(p.tipo) ?? 0) + n(p.minutos));
    m.set(p.motivo, x);
  }
  const filas = [...m.values()].sort((a, b) => b.minutos - a.minutos || a.motivo.localeCompare(b.motivo));
  const total = filas.reduce((s, f) => s + f.minutos, 0);
  let acum = 0;
  return filas.map((f) => {
    acum += f.minutos;
    const tipo = [...f.tipos.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? 'no_planificada';
    return { motivo: f.motivo, categoria: f.categoria, tipo, minutos: f.minutos, veces: f.veces,
      pct: total > 0 ? r1((f.minutos / total) * 100) : 0, acumuladoPct: total > 0 ? r1((acum / total) * 100) : 0 };
  });
}

export function minutosPorTipo(paradas: ParadaProduccion[]): Record<TipoParada, { minutos: number; veces: number }> {
  const r: Record<TipoParada, { minutos: number; veces: number }> = {
    no_planificada: { minutos: 0, veces: 0 }, externa: { minutos: 0, veces: 0 }, planificada: { minutos: 0, veces: 0 },
  };
  for (const p of paradas) { const t = r[p.tipo] ?? r.no_planificada; t.minutos += n(p.minutos); t.veces += 1; }
  return r;
}

export interface Confiabilidad { fallas: number; minutos: number; mtbfH: number | null; mttrMin: number | null }

/** MTBF = horas de marcha ÷ fallas; MTTR = minutos de falla ÷ fallas. Solo fallas mecánicas o eléctricas no planificadas. */
export function confiabilidad(paradas: ParadaProduccion[], marchaH: number): Confiabilidad {
  const f = paradas.filter(esFalla);
  const minutos = f.reduce((s, p) => s + n(p.minutos), 0);
  return {
    fallas: f.length, minutos,
    mtbfH: f.length > 0 && marchaH > 0 ? r1(marchaH / f.length) : null,
    mttrMin: f.length > 0 ? Math.round(minutos / f.length) : null,
  };
}

export interface FilaEquipo extends Confiabilidad { clave: string; equipo: string; linea: string; marchaH: number; sinEquipo: boolean }

/**
 * Por equipo: fallas, MTBF y MTTR. La marcha de cada equipo es la de su línea en el período (la línea corre entera).
 * Las fallas sin equipo van a «Sin equipo» de su línea, para que no se pierdan.
 */
export function porEquipo(paradas: ParadaProduccion[], turnos: TurnoProduccion[]): FilaEquipo[] {
  const marchaLinea = new Map<string, number>();
  for (const t of turnos) marchaLinea.set(t.linea_id, (marchaLinea.get(t.linea_id) ?? 0) + n(t.marcha_h));
  const grupos = new Map<string, { equipo: string; linea_id: string; linea: string; sinEquipo: boolean; paradas: ParadaProduccion[] }>();
  for (const p of paradas.filter(esFalla)) {
    const clave = p.equipo_id ?? `sin:${p.linea_id}`;
    const g = grupos.get(clave) ?? { equipo: p.equipo ?? 'Sin equipo', linea_id: p.linea_id, linea: p.linea, sinEquipo: !p.equipo_id, paradas: [] };
    g.paradas.push(p);
    grupos.set(clave, g);
  }
  return [...grupos.entries()].map(([clave, g]) => {
    const marchaH = r1(marchaLinea.get(g.linea_id) ?? 0);
    return { clave, equipo: g.equipo, linea: g.linea, sinEquipo: g.sinEquipo, marchaH, ...confiabilidad(g.paradas, marchaH) };
  }).sort((a, b) => Number(a.sinEquipo) - Number(b.sinEquipo) || b.minutos - a.minutos);
}

/* ---------- Pestaña Rendimiento y mermas ---------- */

export interface FilaRendimiento {
  fecha: string; linea: string; provisional: boolean; soyaKg: number | null; envasadoKg: number;
  calibres: Record<string, number>; hisExtKg: number; descarteKg: number; rendimientoPct: number | null; sinCierre: boolean;
}

/** Rendimiento por día y calibre de las líneas pesadas: lo envasado de cada producto ÷ la soya del cierre del día. */
export function rendimientoPorDia(lineas: ResumenLinea[], turnos: TurnoProduccion[]): { calibres: string[]; filas: FilaRendimiento[] } {
  const calibres = new Set<string>();
  const kgDia = new Map<string, Record<string, number>>();
  for (const t of turnos) {
    if (t.estimado) continue;
    const k = `${t.linea_id}|${t.fecha}`;
    const c = kgDia.get(k) ?? {};
    for (const p of t.productos ?? []) { c[p.producto] = (c[p.producto] ?? 0) + n(p.kg); calibres.add(p.producto); }
    kgDia.set(k, c);
  }
  const filas: FilaRendimiento[] = [];
  for (const r of lineas) {
    if (r.estimado) continue;
    for (const d of r.dias ?? []) {
      const soya = n(d.soya_kg) > 0 ? n(d.soya_kg) : null;
      filas.push({
        fecha: d.fecha, linea: r.linea, provisional: d.provisional, soyaKg: soya, envasadoKg: n(d.envasado_kg),
        calibres: kgDia.get(`${r.linea_id}|${d.fecha}`) ?? {}, hisExtKg: n(d.his_ext_kg), descarteKg: n(d.descarte_kg),
        rendimientoPct: d.rendimiento_pct === null || d.rendimiento_pct === undefined ? null : Number(d.rendimiento_pct),
        sinCierre: r.registro_consumo === 'dia' && soya === null,
      });
    }
  }
  return { calibres: [...calibres].sort(), filas: filas.sort((a, b) => b.fecha.localeCompare(a.fecha) || a.linea.localeCompare(b.linea)) };
}

export interface TramoMasa { clave: string; texto: string; kg: number; pct: number; tipo: 'producto' | 'hisext' | 'descarte' | 'resto' }

/**
 * Balance de masa del período de una línea pesada: materia prima = productos + HIS-EXT + descarte + resto
 * (agua y pérdida no pesada). El resto con signo negativo indica que salió más de lo que entró.
 */
export function balanceMasa(r: ResumenLinea): { entradaKg: number; tramos: TramoMasa[]; restoPct: number | null } {
  const entrada = n(r.materia_prima_kg);
  const prods = new Map<string, number>();
  for (const p of r.productos ?? []) prods.set(p.producto, (prods.get(p.producto) ?? 0) + n(p.kg));
  const pct = (v: number) => (entrada > 0 ? r1((v / entrada) * 100) : 0);
  const tramos: TramoMasa[] = [...prods.entries()].sort((a, b) => b[1] - a[1])
    .map(([p, kgP]) => ({ clave: p, texto: p, kg: kgP, pct: pct(kgP), tipo: 'producto' as const }));
  tramos.push({ clave: 'hisext', texto: 'HIS-EXT', kg: n(r.his_ext_kg), pct: pct(n(r.his_ext_kg)), tipo: 'hisext' });
  tramos.push({ clave: 'descarte', texto: 'Descarte', kg: n(r.descarte_kg), pct: pct(n(r.descarte_kg)), tipo: 'descarte' });
  const salidas = tramos.reduce((s, t) => s + t.kg, 0);
  const resto = entrada - salidas;
  tramos.push({ clave: 'resto', texto: 'Agua y pérdida no pesada', kg: resto, pct: pct(resto), tipo: 'resto' });
  return { entradaKg: entrada, tramos, restoPct: entrada > 0 ? pct(resto) : null };
}

const PRESENTACIONES: Record<string, string> = { saco_50: 'Saco 50 kg', saco_40: 'Saco 40 kg', big_bag_1200: 'Big bag 1.200 kg', granel: 'Granel' };
export const presentacionTexto = (p: string | null | undefined) => (p ? PRESENTACIONES[p] ?? p : '—');
export const plural = (n: number, uno: string, varios: string) => `${n.toLocaleString('es-BO')} ${n === 1 ? uno : varios}`;

/** Un turno de menos de 1 h de marcha con envasado da un kg/h que no sirve: suele ser un turno abierto tarde para registrar envasado atrasado. */
export const kgHoraDudoso = (t: Pick<TurnoProduccion, 'marcha_h' | 'envasado_kg'>) => t.marcha_h != null && n(t.marcha_h) < 1 && n(t.envasado_kg) > 0;

export const fechaCorta = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;
const DIAS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
export const diaSemana = (f: string) => DIAS[new Date(`${f}T12:00:00Z`).getUTCDay()];
