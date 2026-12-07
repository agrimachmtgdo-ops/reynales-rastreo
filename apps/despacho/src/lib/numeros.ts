/**
 * Un número mal escrito («14.5.2», «abc») se convierte en NaN, y al enviarse a la base
 * NaN se vuelve null sin avisar: el dato se pierde en silencio. Esta revisión lo detiene
 * antes de guardar y señala el campo.
 */
const NOMBRES: Record<string, string> = {
  tonelaje_objetivo: 'el tonelaje',
  toneladas_cargadas: 'las toneladas cargadas',
  toneladas_declaradas: 'las toneladas declaradas',
  capacidad_tn: 'la capacidad',
  lat: 'la latitud',
  lon: 'la longitud',
  radio_m: 'el radio',
};

export interface ErrorNumero {
  ok: false;
  mensaje: string;
  campo: string;
  errorCampo: string;
}

/** Devuelve el primer campo numérico no válido (NaN, infinito o negativo) de la fila a guardar. */
export function revisarNumeros(fila: Record<string, unknown>, { permitirNegativos = [] as string[] } = {}): ErrorNumero | null {
  for (const [campo, valor] of Object.entries(fila)) {
    if (typeof valor !== 'number') continue;
    const negativoMal = valor < 0 && !permitirNegativos.includes(campo);
    if (Number.isFinite(valor) && !negativoMal) continue;
    const nombre = NOMBRES[campo] ?? 'el número';
    return {
      ok: false,
      mensaje: `Revise ${nombre}: escriba solo números, con coma para los decimales (por ejemplo 14,5).`,
      campo,
      errorCampo: negativoMal ? 'No puede ser negativo.' : 'Número no válido.',
    };
  }
  return null;
}

/**
 * Una sola regla para leer cantidades escritas a mano (toneladas, precios, %), con la costumbre
 * boliviana: punto de miles y coma decimal.
 *   «1.500» → 1500 · «1.395» → 1395 · «1.045.650» → 1045650 · «1.395,50» → 1395.5
 *   «12,5» → 12.5 · «12.5» → 12.5 · «0.500» → 0.5 · «1,395.50» → 1395.5 (formato inglés)
 * Devuelve null si está vacío y NaN si no es un número.
 */
export function leerNumero(texto: string | null | undefined): number | null {
  let v = (texto ?? '').trim().replace(/[\s ]/g, '').replace(/^(us\$|\$us|\$|bs\.?)/i, '').replace(/(t|kg|%)$/i, '');
  if (!v) return null;
  const negativo = v.startsWith('-');
  if (negativo) v = v.slice(1);
  if (!/^[\d.,]+$/.test(v)) return NaN;
  let limpio: string;
  if (v.includes('.') && v.includes(',')) {
    // El último separador es el decimal; el otro, de miles.
    limpio = v.lastIndexOf(',') > v.lastIndexOf('.') ? v.replace(/\./g, '').replace(',', '.') : v.replace(/,/g, '');
  } else if (v.includes(',')) {
    // Solo comas: una sola es decimal (12,5); varias son de miles (1,045,650).
    limpio = (v.match(/,/g) ?? []).length > 1 ? v.replace(/,/g, '') : v.replace(',', '.');
  } else if (/^[1-9]\d{0,2}(\.\d{3})+$/.test(v)) {
    // Punto seguido de grupos de tres cifras: miles (1.500, 1.045.650). «0.500» no entra: es decimal.
    limpio = v.replace(/\./g, '');
  } else {
    limpio = v;
  }
  if ((limpio.match(/\./g) ?? []).length > 1) return NaN;
  const n = Number(limpio);
  return Number.isFinite(n) ? (negativo ? -n : n) : NaN;
}
