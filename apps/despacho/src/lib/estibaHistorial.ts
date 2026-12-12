/**
 * P5 · Historial y contabilidad de estiba: movimientos de dinero a las cuadrillas (pagos de semana y anticipos),
 * para la ficha de la cuadrilla y el reporte mensual de pagos. Funciones puras (se prueban sin base de datos).
 */
import type { MedioPago, Unidades } from '@/lib/estiba';

// Sin importar valores de '@/lib/estiba', para que las pruebas con node --test lo carguen solo.
const sacosDe = (u: Unidades) => (u.saco_50 ?? 0) + (u.saco_40 ?? 0) + (u.big_bag_1200 ?? 0);
const sumarDias = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) + d * 86_400_000).toISOString().slice(0, 10);

/** Fila de pagos_estiba como la lee el panel (las anteriores a P3 no tienen número, fecha ni medio). */
export interface FilaPago {
  id: string; semana: string; cuadrilla_id: string; total_bs: number; pagada_en: string;
  numero: string | null; fecha_pago: string | null; medio: MedioPago | null; referencia: string | null;
  recibio: string | null; recibio_ci: string | null; comprobante: string | null; nota: string | null;
  anulado_en: string | null; motivo_anulacion: string | null;
  cuadrilla?: { nombre: string; jefe: string } | null; registro?: { nombre: string | null } | null;
  /** M3 (v5): nombre y jefe de la cuadrilla el día del pago. */
  cuadrilla_nombre?: string | null; cuadrilla_jefe?: string | null;
}
/** Fila de anticipos_estiba como la lee el panel. */
export interface FilaAnticipo {
  id: string; numero: string; semana: string; cuadrilla_id: string; fecha: string; monto_bs: number; medio: MedioPago;
  referencia: string | null; recibio: string; recibio_ci: string; comprobante: string | null; nota: string | null;
  supera_tope: boolean; creado_en: string; anulado_en: string | null; motivo_anulacion: string | null;
  cuadrilla?: { nombre: string; jefe: string } | null; registro?: { nombre: string | null } | null;
  /** C3 (v5): anticipo grande; mientras no tenga aprobado_en no se entrega ni cuenta. M3: nombre y jefe del día. */
  por_aprobar?: boolean | null; aprobado_en?: string | null; cuadrilla_nombre?: string | null; cuadrilla_jefe?: string | null;
}
/** Fila de liquidaciones_estiba (semana cerrada) para el historial de la cuadrilla. */
export interface FilaLiquidacion {
  id: string; semana: string; cuadrilla_id: string; estado: 'cerrada' | 'aprobada' | 'pagada'; camiones: number; unidades: Unidades;
  total_bs: number; anticipos_bs?: number | null; saldo_anterior_bs?: number | null; saldo_bs?: number | null; saldo_llevado_a?: string | null;
}

export type TipoMovimiento = 'pago' | 'anticipo';
export interface Movimiento {
  id: string; tipo: TipoMovimiento; fecha: string; numero: string | null; semana: string;
  cuadrilla_id: string; cuadrilla: string; jefe: string; monto: number; medio: MedioPago | null; referencia: string | null;
  recibio: string | null; recibio_ci: string | null; comprobante: boolean; nota: string | null; supera_tope: boolean;
  registro: string | null; anulado: boolean; motivo_anulacion: string | null;
  /** Anticipo grande que todavía espera aprobación: no salió de caja. */
  por_aprobar?: boolean;
}

/** Día (Bolivia) de un instante ISO. */
const diaBolivia = (iso: string) => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date(iso));

/** Pagos y anticipos en una sola lista, del más reciente al más antiguo. Un pago sin fecha (anterior a P3) usa el día en que se marcó. */
export function movimientos(pagos: FilaPago[], anticipos: FilaAnticipo[]): Movimiento[] {
  const lista: Movimiento[] = [
    ...pagos.map((p): Movimiento => ({
      id: p.id, tipo: 'pago', fecha: p.fecha_pago ?? diaBolivia(p.pagada_en), numero: p.numero, semana: p.semana,
      cuadrilla_id: p.cuadrilla_id, cuadrilla: p.cuadrilla_nombre ?? p.cuadrilla?.nombre ?? '', jefe: p.cuadrilla_jefe ?? p.cuadrilla?.jefe ?? '', monto: Number(p.total_bs),
      medio: p.medio, referencia: p.referencia, recibio: p.recibio, recibio_ci: p.recibio_ci, comprobante: !!p.comprobante, nota: p.nota,
      supera_tope: false, registro: p.registro?.nombre ?? null, anulado: !!p.anulado_en, motivo_anulacion: p.motivo_anulacion,
    })),
    ...anticipos.map((a): Movimiento => ({
      id: a.id, tipo: 'anticipo', fecha: a.fecha, numero: a.numero, semana: a.semana,
      cuadrilla_id: a.cuadrilla_id, cuadrilla: a.cuadrilla_nombre ?? a.cuadrilla?.nombre ?? '', jefe: a.cuadrilla_jefe ?? a.cuadrilla?.jefe ?? '', monto: Number(a.monto_bs),
      medio: a.medio, referencia: a.referencia, recibio: a.recibio, recibio_ci: a.recibio_ci, comprobante: !!a.comprobante, nota: a.nota,
      supera_tope: a.supera_tope, registro: a.registro?.nombre ?? null, anulado: !!a.anulado_en, motivo_anulacion: a.motivo_anulacion,
      por_aprobar: !!a.por_aprobar && !a.aprobado_en,
    })),
  ];
  return lista.sort((x, y) => y.fecha.localeCompare(x.fecha) || (x.tipo === y.tipo ? (y.numero ?? '').localeCompare(x.numero ?? '') : x.tipo === 'anticipo' ? 1 : -1));
}

const r2 = (n: number) => Math.round(n * 100) / 100;

/**
 * Totales de un conjunto de movimientos (los anulados no cuentan): pagado por semanas, entregado en anticipos,
 * total que salió de caja, por medio y por cuadrilla, y cuántos con monto no tienen comprobante.
 */
export function totalesMovimientos(lista: Movimiento[]) {
  // Un anticipo por aprobar todavía no salió de caja: no suma (ni cuenta como sin comprobante).
  const vigentes = lista.filter((m) => !m.anulado && !m.por_aprobar);
  const pagos = vigentes.filter((m) => m.tipo === 'pago');
  const anticipos = vigentes.filter((m) => m.tipo === 'anticipo');
  const porMedio: Record<string, number> = {};
  const porCuadrilla = new Map<string, { cuadrilla_id: string; nombre: string; jefe: string; semanas: number; pagos: number; anticipos: number; total: number }>();
  for (const m of vigentes) {
    const medio = m.medio ?? 'sin_medio';
    porMedio[medio] = r2((porMedio[medio] ?? 0) + m.monto);
    const c = porCuadrilla.get(m.cuadrilla_id) ?? { cuadrilla_id: m.cuadrilla_id, nombre: m.cuadrilla, jefe: m.jefe, semanas: 0, pagos: 0, anticipos: 0, total: 0 };
    if (m.tipo === 'pago') { c.semanas += 1; c.pagos = r2(c.pagos + m.monto); } else c.anticipos = r2(c.anticipos + m.monto);
    c.total = r2(c.total + m.monto);
    porCuadrilla.set(m.cuadrilla_id, c);
  }
  return {
    pagado: r2(pagos.reduce((s, m) => s + m.monto, 0)),
    semanas: pagos.length,
    anticipos: r2(anticipos.reduce((s, m) => s + m.monto, 0)),
    cantidadAnticipos: anticipos.length,
    total: r2(vigentes.reduce((s, m) => s + m.monto, 0)),
    sinComprobante: vigentes.filter((m) => m.monto > 0 && !m.comprobante).length,
    anulados: lista.filter((m) => m.anulado).length,
    porAprobar: lista.filter((m) => !m.anulado && m.por_aprobar).length,
    porMedio,
    porCuadrilla: [...porCuadrilla.values()].sort((a, b) => b.total - a.total || a.nombre.localeCompare(b.nombre)),
  };
}

/** Saldo de una cuadrilla: lo cerrado o aprobado sin pagar y el saldo en contra que aún no pasó a otra semana. */
export function saldoCuadrilla(liqs: FilaLiquidacion[]) {
  const porPagar = liqs.filter((l) => l.estado !== 'pagada' && Number(l.total_bs) > 0);
  return {
    porPagar: r2(porPagar.reduce((s, l) => s + Number(l.total_bs), 0)),
    semanasPorPagar: porPagar.map((l) => ({ semana: l.semana, estado: l.estado, total: Number(l.total_bs) })).sort((a, b) => b.semana.localeCompare(a.semana)),
    enContra: r2(liqs.filter((l) => Number(l.saldo_bs ?? 0) < 0 && !l.saldo_llevado_a).reduce((s, l) => s + Number(l.saldo_bs), 0)),
  };
}

/** Sacos y camiones de las semanas cerradas cuyo lunes cae en el mes (AAAA-MM). */
export function cargaDelMes(liqs: FilaLiquidacion[], mes: string) {
  const del = liqs.filter((l) => l.semana.slice(0, 7) === mes);
  return { sacos: del.reduce((s, l) => s + sacosDe(l.unidades ?? {}), 0), camiones: del.reduce((s, l) => s + Number(l.camiones), 0), semanas: del.length };
}

/** «23 al 29 nov» de la semana que empieza ese lunes. */
export function rangoSemana(lunes: string): string {
  const fin = sumarDias(lunes, 6);
  const f = (d: string, mes: boolean) => {
    const x = new Date(`${d}T12:00:00Z`);
    return mes ? x.toLocaleDateString('es-BO', { day: 'numeric', month: 'short', timeZone: 'UTC' }).replace('.', '') : String(x.getUTCDate());
  };
  return lunes.slice(5, 7) === fin.slice(5, 7) ? `${f(lunes, false)} al ${f(fin, true)}` : `${f(lunes, true)} al ${f(fin, true)}`;
}

/** Mes AAAA-MM pedido por la dirección, o el actual. */
export const mesValido = (x: unknown, hoy: string) => (typeof x === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(x) && x <= hoy.slice(0, 7) ? x : hoy.slice(0, 7));
