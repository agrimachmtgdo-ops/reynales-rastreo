import type { Permisos } from './perfiles.ts';

/**
 * Conteo a ciegas (Almacenes v2.0): mientras hay un conteo físico abierto, quien puede contar no ve saldos, tampoco por
 * las pantallas, búsquedas y descargas anteriores. Producción, Gerencia y el administrador conservan la consulta.
 * La regla vive en la base (alm_ve_saldos); aquí solo se decide qué hacer con su respuesta.
 */
export type SaldosAlmacen = 'visibles' | 'en_conteo' | 'sin_respuesta';

export const aplicaConteoCiego = (p: Pick<Permisos, 'registraLotes' | 'veBalance'>) => p.registraLotes && !p.veBalance;

export function leerSaldosAlmacen(r: { data: unknown; error: { code?: string | null } | null }): SaldosAlmacen {
  // La base todavía no tiene Almacenes v2.0: nada cambia.
  if (r.error) return r.error.code === 'PGRST202' || r.error.code === '42883' ? 'visibles' : 'sin_respuesta';
  return r.data === true ? 'visibles' : 'en_conteo';
}

/** Descargas que traen saldos por lote. */
export const descargaConSaldos = (camino: string) => /^\/(lotes|almacen)\/(exportar|inventario\/exportar|movimientos\/(exportar|pdf|producto)|resumen\/(exportar|pdf)|existencias\/(exportar|pdf))$/.test(camino);
