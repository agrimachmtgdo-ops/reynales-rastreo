/** Error que devuelve el servidor o la red al enviar algo guardado en el teléfono. */
export interface ErrorEnvio { code?: string; message?: string }

/**
 * ¿Conviene reintentar la entrega? Sí con falta de señal y con fallas pasajeras del servidor (demora, base ocupada, sesión vencida).
 * No cuando el servidor la revisó y la rechazó: regla del viaje (P0001), sin acceso (42501) o dato inválido (clases 22 y 23).
 */
export function entregaSeReintenta(error: ErrorEnvio | null | undefined): boolean {
  return !/^(P0001|42501|2[23][0-9A-Z]{3})$/.test(error?.code ?? '');
}

/** Rechazo que el chofer resuelve en la app: la entrega guardada espera, no se descarta. */
export function esperaAlChofer(error: ErrorEnvio | null | undefined): boolean {
  return /aceptar la política/i.test(error?.message ?? '');
}
