/**
 * O5 · Netback para gerencia (solo informativo, no cambia la emisión).
 * Netback planta (USD/t) = precio neto − flete terrestre hasta el puerto − gastos portuarios − flete marítimo,
 * comparado con el piso de la planta (precio de referencia FCA/EXW en el lugar de carga).
 */

/** Tarifa de flete de Catálogos → Tarifas (tarifas_ruta) con los kg por unidad de su tipo. */
export interface TarifaFlete {
  tarifa: number;
  tarifa_tipo: string;
  moneda: 'BOB' | 'USD';
  /** kg por unidad del tipo de tarifa; null = por viaje (camión completo). */
  kg_por_unidad: number | null;
  origen_id: string | null;
  transportista_id: string | null;
  vigente_desde: string;
}

/**
 * Elige la tarifa de referencia: primero las del lugar de carga como origen (si no hay, las sin origen); entre ellas,
 * la general (sin transportista) más reciente; si solo hay de transportistas, la más alta (criterio prudente).
 */
export function elegirTarifa(tarifas: TarifaFlete[], origenId: string | null): TarifaFlete | null {
  const delOrigen = tarifas.filter((t) => origenId && t.origen_id === origenId);
  const grupo = delOrigen.length ? delOrigen : tarifas.filter((t) => !t.origen_id);
  if (!grupo.length) return null;
  const generales = grupo.filter((t) => !t.transportista_id).sort((a, b) => b.vigente_desde.localeCompare(a.vigente_desde));
  if (generales.length) return generales[0]!;
  return [...grupo].sort((a, b) => b.tarifa - a.tarifa)[0]!;
}

/** Flete por tonelada en USD. Por viaje se reparte entre las toneladas de un camión. En Bs sin tipo de cambio: null. */
export function fleteUsdPorTn(t: TarifaFlete, tc: number | null, tnPorCamion: number): number | null {
  const porTn = t.kg_por_unidad == null ? t.tarifa / tnPorCamion : t.tarifa * (1000 / Number(t.kg_por_unidad));
  if (t.moneda === 'USD') return porTn;
  return tc && tc > 0 ? porTn / tc : null;
}

/** Precio neto de la cotización pasado a USD/t (en Bs se divide por el tipo de cambio de la cotización). */
export function netoUsd(neto: number, moneda: 'USD' | 'BOB', tc: number | null): number | null {
  if (moneda === 'USD') return neto;
  return tc && tc > 0 ? neto / tc : null;
}

export interface Netback {
  netback: number;
  /** netback − piso; null sin piso de la planta. */
  diferencia: number | null;
  sobrePiso: boolean | null;
}

/** Netback planta y su comparación con el piso. */
export function calcularNetback(neto: number, flete: number, portuarios: number, maritimo: number, piso: number | null): Netback {
  const netback = Math.round((neto - flete - portuarios - maritimo) * 100) / 100;
  const diferencia = piso == null ? null : Math.round((netback - piso) * 100) / 100;
  return { netback, diferencia, sobrePiso: diferencia == null ? null : diferencia >= 0 };
}
