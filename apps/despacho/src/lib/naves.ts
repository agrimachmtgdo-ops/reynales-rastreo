/** Naves de almacén que siempre se ofrecen; se suman las que ya se usaron en lotes recientes. */
export const NAVES_BASE = ['Nave 1', 'Nave 2', 'Nave 3'];

/** Hasta `max` naves para elegir con un toque: primero las fijas, luego las usadas (sin repetir). */
export function navesSugeridas(usadas: (string | null | undefined)[], max = 6): string[] {
  const limpias = usadas.map((x) => x?.trim()).filter((x): x is string => Boolean(x));
  return [...new Set([...NAVES_BASE, ...limpias])].slice(0, max);
}
