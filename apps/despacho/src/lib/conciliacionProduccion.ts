/**
 * Producción v2 · P4: pestañas «Silos y factor» y «Conciliación» de Reportes (diseños Subframe aprobados el
 * 13-dic-2026). Todo puro, para poder probarlo.
 */
import type { CorteResumen, ResumenLinea } from './resumenProduccion';
import type { TurnoProduccion } from './reportesProduccion';

export type MotivoConciliacion = 'envasado_directo' | 'factor' | 'conteo' | 'otro_periodo' | 'otro';
export const MOTIVOS_CONCILIACION: Record<MotivoConciliacion, string> = {
  envasado_directo: 'Envasado directo sin llenado (antes del cambio del 13/12)',
  factor: 'Factor desactualizado',
  conteo: 'Conteo de silo con error',
  otro_periodo: 'Harina de otro período',
  otro: 'Otro (con nota)',
};
export interface MotivoTurno { turno_id: string; motivo: MotivoConciliacion; nota: string | null; por: string | null; en: string }

/** Lote a granel en los silos de una línea, por día de llenado (lotes_en_silos). */
export interface LoteEnSilos { fecha: string; silos: string[]; lotes: string[]; entro_kg: number; saldo_kg: number; salio_kg: number; dias: number; cerrado: boolean }

const n = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);

/** Diferencia que pide motivo: más de 1 % de lo estimado y más de 50 kg. */
export const pideMotivo = (difKg: number, baseKg: number) => Math.abs(difKg) > Math.max(50, Math.abs(baseKg) * 0.01);

export type EstadoConciliacion = 'abierto' | 'sin_diferencia' | 'falta_motivo' | 'con_motivo';
export interface FilaConciliacion {
  turno: TurnoProduccion; estimadoKg: number; envasadoKg: number; diferenciaKg: number | null;
  medido: string | null; estado: EstadoConciliacion; motivo: MotivoTurno | null;
}

/** El corte que cubre una fecha (desde ≤ fecha ≤ hasta). */
export function corteDe(fecha: string, cortes: CorteResumen[] | null | undefined): CorteResumen | null {
  return (cortes ?? []).find((c) => c.desde <= fecha && fecha <= c.hasta) ?? null;
}

/**
 * Harina por turno: estimado a silos frente a lo envasado en el turno. Lo que entra al silo y no se envasa no es
 * diferencia (queda en el silo y se mide en el corte); sí lo es envasar más de lo estimado (p. ej. envasado directo).
 */
export function filasConciliacion(turnos: TurnoProduccion[], motivos: MotivoTurno[], cortes: CorteResumen[]): FilaConciliacion[] {
  const porTurno = new Map(motivos.map((m) => [m.turno_id, m]));
  return turnos.filter((t) => t.estimado && (n(t.llenado_kg) > 0 || n(t.envasado_kg) > 0)).map((t) => {
    const est = n(t.llenado_kg);
    const env = n(t.envasado_kg);
    const c = corteDe(t.fecha, cortes);
    const medido = c ? (c.estado === 'aprobado' ? `Corte ${c.hasta.slice(8, 10)}/${c.hasta.slice(5, 7)}/${c.hasta.slice(0, 4)}` : `Corte ${c.hasta.slice(8, 10)}/${c.hasta.slice(5, 7)}/${c.hasta.slice(0, 4)} por aprobar`) : null;
    const motivo = porTurno.get(t.id) ?? null;
    if (t.estado === 'abierto') return { turno: t, estimadoKg: est, envasadoKg: env, diferenciaKg: null, medido, estado: 'abierto' as const, motivo };
    const dif = Math.round((env - est) * 10) / 10;
    const pide = dif > 0 && pideMotivo(dif, est);
    return {
      turno: t, estimadoKg: est, envasadoKg: env, diferenciaKg: pide ? dif : 0, medido,
      estado: !pide ? 'sin_diferencia' as const : motivo ? 'con_motivo' as const : 'falta_motivo' as const, motivo,
    };
  }).sort((a, b) => b.turno.fecha.localeCompare(a.turno.fecha) || (b.turno.turno ?? '').localeCompare(a.turno.turno ?? ''));
}

export type ResultadoCuadre = 'cuadra' | 'con_motivo' | 'falta_motivo' | 'no_cuadra' | 'sin_datos';
export interface Cuadre { clave: string; que: string; cifras: string; diferenciaKg: number | null; resultado: ResultadoCuadre }

const kgT = (v: number) => Math.round(v).toLocaleString('es-BO');

/** Pruebas de cuadre del período con las cifras que ya leen el Tablero y Reportes. */
export function cuadres(resumen: ResumenLinea[], turnos: TurnoProduccion[], filas: FilaConciliacion[], silosKg: number): Cuadre[] {
  const out: Cuadre[] = [];
  const pesadas = resumen.filter((r) => !r.estimado && r.turnos > 0);
  if (pesadas.length) {
    const tablero = pesadas.reduce((s, r) => s + n(r.envasado_kg), 0);
    const ids = new Set(pesadas.map((r) => r.linea_id));
    const reportes = turnos.filter((t) => ids.has(t.linea_id)).reduce((s, t) => s + n(t.envasado_kg), 0);
    const dif = Math.round(reportes - tablero);
    out.push({ clave: 'envasado', que: 'Envasado de líneas pesadas: Tablero = Reportes por turno', cifras: `${kgT(tablero)} · ${kgT(reportes)} kg`,
      diferenciaKg: dif, resultado: Math.abs(dif) <= 1 ? 'cuadra' : 'no_cuadra' });
    const entrada = pesadas.reduce((s, r) => s + n(r.materia_prima_kg), 0);
    if (entrada > 0) {
      const env = pesadas.reduce((s, r) => s + n(r.envasado_kg), 0);
      const his = pesadas.reduce((s, r) => s + n(r.his_ext_kg), 0);
      const desc = pesadas.reduce((s, r) => s + n(r.descarte_kg), 0);
      const rep = pesadas.reduce((s, r) => s + n(r.reproceso_kg), 0);
      const resto = entrada - env - his - desc - rep;
      out.push({ clave: 'masa', que: 'Masa: entró = envasado + HIS-EXT + descarte' + (rep ? ' + reproceso' : ''),
        cifras: `${kgT(entrada)} = ${kgT(env)} + ${kgT(his)} + ${kgT(desc)}${rep ? ` + ${kgT(rep)}` : ''} kg`,
        diferenciaKg: Math.round(resto), resultado: Math.abs(resto) <= Math.max(1, entrada * 0.01) ? 'cuadra' : 'no_cuadra' });
    } else {
      out.push({ clave: 'masa', que: 'Masa: entró = envasado + HIS-EXT + descarte', cifras: 'Sin cierre del día con materia prima en el período', diferenciaKg: null, resultado: 'sin_datos' });
    }
  }
  const harina = resumen.filter((r) => r.estimado && r.harina && (r.turnos > 0 || n(r.llenado_kg) > 0));
  if (harina.length) {
    const est = harina.reduce((s, r) => s + n(r.llenado_kg), 0);
    const env = harina.reduce((s, r) => s + n(r.harina?.envasado_real_kg), 0);
    const dif = Math.round(env + silosKg - est);
    const faltan = filas.filter((f) => f.estado === 'falta_motivo').length;
    const conDif = filas.some((f) => f.estado === 'con_motivo');
    const bien = !pideMotivo(dif, est);
    out.push({ clave: 'harina', que: 'Harina: estimado = envasado + saldo en silos',
      cifras: `Est. ${kgT(est)} ${bien ? '=' : '≠'} envasado ${kgT(env)} + saldo est. ${kgT(silosKg)} kg`,
      diferenciaKg: dif, resultado: bien ? 'cuadra' : faltan ? 'falta_motivo' : conDif ? 'con_motivo' : 'no_cuadra' });
  }
  return out;
}

/** Cascada de los silos: orden de llenado y el que se está llenando (el más reciente con lugar, según lotes). */
export function ordenCascada(codigos: string[]): string { return [...codigos].sort((a, b) => a.localeCompare(b)).join(' → '); }

export const sumaKg = (xs: { kg?: number | null }[]) => xs.reduce((s, x) => s + n(x.kg), 0);
