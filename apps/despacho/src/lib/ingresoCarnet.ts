/**
 * Ingreso con carnet: el personal de planta sin correo (jefes de turno) entra con su número de carnet.
 * Supabase solo acepta correo, así que el carnet se convierte en un correo interno fijo
 * (nadie lo lee; la cuenta se crea con «Auto Confirm User»).
 */
export const DOMINIO_CARNET = 'planta.reynales.bo';

/** Carnet válido: empieza con número, 4 a 15 letras o números (se admite extensión, p. ej. «1234567-1A»). */
const CARNET = /^[0-9][0-9a-z-]{3,14}$/;

/** Limpia un carnet: sin espacios ni puntos, en minúsculas. */
export function limpiarCarnet(texto: string): string {
  return texto.trim().toLowerCase().replace(/[\s.]/g, '');
}

/** Correo interno que corresponde a un carnet. */
export function correoDeCarnet(carnet: string): string {
  return `${limpiarCarnet(carnet)}@${DOMINIO_CARNET}`;
}

/**
 * Lo que la persona escribió en «Correo o carnet» → correo con el que se ingresa.
 * Devuelve null si no es un correo ni un carnet válido.
 */
export function correoDeIngreso(texto: string): string | null {
  const t = texto.trim().toLowerCase();
  if (!t) return null;
  if (t.includes('@')) return t;
  const c = limpiarCarnet(t);
  return CARNET.test(c) ? correoDeCarnet(c) : null;
}

/** Para mostrar: «Carnet 10308711» si la cuenta es de carnet; si no, el correo tal cual. */
export function mostrarCuenta(correo: string | null): string {
  if (!correo) return '';
  const sufijo = `@${DOMINIO_CARNET}`;
  return correo.toLowerCase().endsWith(sufijo) ? `Carnet ${correo.slice(0, -sufijo.length)}` : correo;
}
