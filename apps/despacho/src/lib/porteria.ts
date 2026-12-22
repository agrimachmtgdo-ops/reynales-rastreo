import { faltaMigracion } from './errores.ts';

/** Cómo salió la lectura de una fuente de Portería (los camiones de misiones o las ventas locales de una planta). */
export type EstadoFuente = 'con_datos' | 'sin_cargas' | 'falla' | 'no_habilitada';

export function estadoFuente(error: { code?: string } | null | undefined, cantidad: number): EstadoFuente {
  if (faltaMigracion(error)) return 'no_habilitada';
  if (error) return 'falla';
  return cantidad > 0 ? 'con_datos' : 'sin_cargas';
}

/** ¿Se puede decir «no hay»? Solo si la consulta respondió: una consulta fallida no es una lista vacía. */
export const seLeyo = (e: EstadoFuente) => e === 'con_datos' || e === 'sin_cargas';

export function textoFuente(e: EstadoFuente, hora: string): string {
  switch (e) {
    case 'con_datos': return `Datos actualizados ${hora}`;
    case 'sin_cargas': return `Sin cargas · consultado ${hora}`;
    case 'falla': return `Consulta fallida ${hora}`;
    case 'no_habilitada': return 'Función no habilitada en esta base';
  }
}

/** Fila mínima que se recuerda para consultar durante un corte (sin botones: no autoriza ninguna salida). */
export interface FilaRecordada { titulo: string; texto: string }
