/**
 * Traduce los errores técnicos de la base (permisos, duplicados) a un mensaje para el operador.
 * Los mensajes que ya escribe el sistema en español se devuelven tal cual.
 */
export function mensajeError(error: { code?: string; message?: string } | null | undefined, porDefecto = 'No se pudo guardar.'): string {
  if (!error) return porDefecto;
  const texto = (error.message ?? '').replace(/^.*?ERROR:\s*/, '');
  if (error.code === '42501' || /row-level security|permission denied/i.test(texto)) {
    return 'No tiene permiso para esta acción. La hacen logística o el administrador.';
  }
  if (/misiones_envio_vivo/.test(texto)) return 'Este envío ya tiene otra misión activa.';
  if (error.code === '23505' || /duplicate key/i.test(texto)) return 'Ese dato ya está registrado: revise si se guardó antes.';
  if (error.code === 'PGRST202' || /Could not find the function/i.test(texto)) {
    return 'Falta aplicar una actualización de la base de datos. Avise al administrador.';
  }
  return texto || porDefecto;
}

/** Mensaje cuando un cambio no tocó ninguna fila (las reglas de acceso lo ignoraron sin error). */
export const SIN_PERMISO_CAMBIO = 'No se guardó: no tiene permiso para cambiar estos datos.';

/**
 * Error de lectura de la base. Se lanza para que la página muestre la pantalla de error (error.tsx)
 * en vez de un «no existe» o una lista vacía engañosa cuando en realidad la consulta falló.
 */
export class ErrorConsulta extends Error {
  readonly codigo?: string;
  constructor(que: string, error: { code?: string; message?: string }) {
    super(`No se pudo leer ${que}: ${error.message ?? 'error desconocido'}`);
    this.name = 'ErrorConsulta';
    this.codigo = error.code;
  }
}

/** Devuelve los datos de una consulta o lanza ErrorConsulta si la consulta falló. */
export function datosOError<T>(resultado: { data: T; error: { code?: string; message?: string } | null }, que: string): T {
  if (resultado.error) throw new ErrorConsulta(que, resultado.error);
  return resultado.data;
}
