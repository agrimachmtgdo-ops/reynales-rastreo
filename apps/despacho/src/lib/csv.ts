/** ¿Excel leería este texto como fórmula? Empieza con = + - @ y no es un número. */
export const pareceFormula = (t: string) => /^[=+\-@\t\r]/.test(t) && !/^-?\d+([.,]\d+)?( ?%)?$/.test(t);

/**
 * Celda de un CSV para Excel en español (separador «;»).
 * Un texto que empieza con = + - @ (por ejemplo una factura o una razón social escrita así)
 * Excel lo ejecutaría como fórmula: se le antepone un apóstrofo para que quede como texto.
 * Los números (también los negativos, con coma o punto) se dejan como están.
 */
export function celdaCsv(v: unknown): string {
  let t = v === null || v === undefined ? '' : String(v);
  if (pareceFormula(t)) t = `'${t}`;
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
}
