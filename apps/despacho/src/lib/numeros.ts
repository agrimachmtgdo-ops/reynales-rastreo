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
