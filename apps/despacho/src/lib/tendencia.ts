/**
 * Reportes R5: tendencia de 12 meses y reporte del mes.
 * Agrupa por mes (hora de Bolivia) lo que ya calculan Operación (reporte_entregas)
 * y Cumplimiento (reporte_cumplimiento). No necesita datos nuevos.
 */
import { fronteraPorCamion, hoyBolivia, mediana, resumir, type FilaReporte } from './reportes';
import { resumirCumplimiento, type EnvioCumplimiento } from './cumplimiento';

export const MES_VALIDO = /^\d{4}-(0[1-9]|1[0-2])$/;

/** AAAA-MM desplazado n meses. */
export function mesVecino(mes: string, delta: number): string {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const d = new Date(Date.UTC(a, m - 1 + delta, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}

/** «noviembre de 2026» o, corto, «nov 26». */
export function nombreMes(mes: string, corto = false): string {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const d = new Date(Date.UTC(a, m - 1, 1));
  if (!corto) return d.toLocaleDateString('es-BO', { month: 'long', year: 'numeric', timeZone: 'UTC' });
  return `${d.toLocaleDateString('es-BO', { month: 'short', timeZone: 'UTC' }).replace('.', '')} ${String(a).slice(2)}`;
}

/** Primer y último día de un mes; el mes en curso llega hasta hoy. */
export function periodoMes(mes: string, hoy = hoyBolivia()) {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const fin = `${mes}-${String(new Date(Date.UTC(a, m, 0)).getUTCDate()).padStart(2, '0')}`;
  return { desde: `${mes}-01`, hasta: fin < hoy ? fin : hoy, nombre: nombreMes(mes), enCurso: fin >= hoy };
}

/** Los n meses que terminan en «hasta», del más antiguo al más reciente. */
export function ultimosMeses(hasta: string, n = 12): string[] {
  return Array.from({ length: n }, (_, i) => mesVecino(hasta, i - n + 1));
}

/** Mes (Bolivia) de una fecha y hora ISO o de una fecha AAAA-MM-DD. */
export const mesDe = (iso: string) => (iso.length === 10 ? iso.slice(0, 7) : hoyBolivia(new Date(iso)).slice(0, 7));

export interface MesTendencia {
  mes: string;
  nombre: string;
  corto: string;
  entregas: number;
  toneladas: number;
  /** Misiones con llegada estimada al salir y las que llegaron dentro (R2a). */
  conEstimada: number;
  aTiempo: number;
  puntualidad: number | null;
  conOtif: number;
  otif: number;
  pctOtif: number | null;
  viajeMediana: number | null;
  fronteraMediana: number | null;
  conFrontera: number;
}

/**
 * Una fila por mes. Entregas, toneladas, llegada contra lo estimado y tiempos: por mes de entrega.
 * OTIF: por mes de la fecha comprometida del envío (como en Cumplimiento).
 */
export function tendenciaMensual(filas: FilaReporte[], envios: EnvioCumplimiento[], meses: string[]): MesTendencia[] {
  return meses.map((mes) => {
    const delMes = filas.filter((f) => mesDe(f.entrega) === mes);
    const r = resumir(delMes);
    const c = resumirCumplimiento(envios.filter((e) => e.comprometida.slice(0, 7) === mes));
    const fronteras = fronteraPorCamion(delMes);
    return {
      mes, nombre: nombreMes(mes), corto: nombreMes(mes, true),
      entregas: r.entregas, toneladas: r.toneladas,
      conEstimada: r.conEstimada, aTiempo: r.aTiempo, puntualidad: r.conEstimada ? r.aTiempo / r.conEstimada : null,
      conOtif: c.conOtif, otif: c.otif, pctOtif: c.pctOtif,
      viajeMediana: r.viajeMediana, fronteraMediana: mediana(fronteras), conFrontera: fronteras.length,
    };
  });
}

/** Diferencia en puntos porcentuales: «+5 pp», «−3 pp» o null. */
export function puntos(actual: number | null, anterior: number | null): string | null {
  if (actual === null || anterior === null) return null;
  const d = Math.round((actual - anterior) * 100);
  return d === 0 ? '= igual' : `${d > 0 ? '+' : '−'}${Math.abs(d)} pp`;
}
