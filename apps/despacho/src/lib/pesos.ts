/**
 * Lectura de pesos escritos a mano, como en Bolivia: «45.650» o «45 650» son 45.650 kg (punto de miles),
 * y «29,6» son 29,6 t (coma decimal). Devuelven null si está vacío y NaN si no es un número.
 */
export function leerKg(texto: string): number | null {
  const v = texto.trim().replace(/\s*kg$/i, '');
  if (!v) return null;
  // Miles con punto, coma o espacio: 45.650 · 45,650 · 45 650 · 1.045.650
  if (/^\d{1,3}([.,\s]\d{3})+$/.test(v)) return Number(v.replace(/[.,\s]/g, ''));
  // Miles con punto y decimales con coma: 45.650,5
  if (/^\d{1,3}(\.\d{3})+,\d+$/.test(v)) return Number(v.replace(/\./g, '').replace(',', '.'));
  return Number(v.replace(/\s/g, '').replace(',', '.'));
}

export function leerToneladas(texto: string): number | null {
  const v = texto.trim().replace(/\s*t$/i, '');
  if (!v) return null;
  return Number(v.replace(/\s/g, '').replace(',', '.'));
}
