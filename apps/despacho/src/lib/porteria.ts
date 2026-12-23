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

/** F6: controles que decide gerencia; el resto de lo que falta lo completa almacén. */
const DE_GERENCIA = ['Autorización de crédito', 'Diferencia de peso sin resolver'];
export function aQuienLlamar(faltantes: string[]): 'almacén' | 'gerencia' | 'Calidad' {
  // El producto lo libera Calidad; ninguna otra autorización lo reemplaza.
  if (faltantes.length > 0 && faltantes.every((f) => f.startsWith('Calidad:'))) return 'Calidad';
  return faltantes.length > 0 && faltantes.every((f) => DE_GERENCIA.includes(f)) ? 'gerencia' : 'almacén';
}

/** Los cuatro casos de una salida. Una irregular ya ocurrió: registrarla no la autoriza. */
export type SituacionSalida = 'autorizada' | 'con_excepcion' | 'pendiente' | 'irregular';
export function situacionSalida(c: { salida: string | null; salida_autorizada: boolean | null; puede_salir: boolean }, excepciones: string[]): SituacionSalida {
  if (c.salida ? !c.salida_autorizada : !c.puede_salir) return c.salida ? 'irregular' : 'pendiente';
  return excepciones.length > 0 ? 'con_excepcion' : 'autorizada';
}
export const textoExcepcion = (excepciones: string[]) => `Autorización excepcional de Gerencia: ${excepciones.join(', ').toLowerCase()}`;

/** Fila mínima que se recuerda para consultar durante un corte (sin botones: no autoriza ninguna salida). */
export interface FilaRecordada { titulo: string; texto: string }

/** Lo mínimo de sessionStorage (para probar sin navegador). */
export type Almacen = Pick<Storage, 'getItem' | 'setItem' | 'removeItem' | 'key' | 'length'>;
type Guardada = { usuario: string; leida: string; filas: FilaRecordada[] };
const PREFIJO = 'porteria:';
/** Pasado un turno, la lista guardada ya no sirve ni como consulta. */
const VIGENCIA_MS = 12 * 3_600_000;

function borrar(a: Almacen, quitar: (clave: string) => boolean) {
  for (let i = a.length - 1; i >= 0; i--) {
    const k = a.key(i);
    if (k?.startsWith(PREFIJO) && quitar(k)) a.removeItem(k);
  }
}

/** Borra las listas guardadas de Portería (al cerrar sesión o al abrir el ingreso). */
export const olvidarPorteria = (a: Almacen) => borrar(a, () => true);

/** Borra lo que otra persona dejó guardado en este equipo. Se llama en cada carga, antes de leer o guardar. */
export const olvidarDeOtros = (a: Almacen, usuario: string) => borrar(a, (k) => !k.startsWith(`${PREFIJO}${usuario}:`));

export function recordarLista(a: Almacen, usuario: string, clave: string, leida: string, filas: FilaRecordada[]) {
  a.setItem(`${PREFIJO}${usuario}:${clave}`, JSON.stringify({ usuario, leida, filas } satisfies Guardada));
}

/** Última lista de esta misma persona, si no venció. Sin usuario conocido no se muestra nada. */
export function listaRecordada(a: Almacen, usuario: string, clave: string, ahora = Date.now()): { leida: string; filas: FilaRecordada[] } | null {
  if (!usuario) return null;
  try {
    const g = JSON.parse(a.getItem(`${PREFIJO}${usuario}:${clave}`) ?? 'null') as Guardada | null;
    if (!g || g.usuario !== usuario || !(ahora - Date.parse(g.leida) < VIGENCIA_MS)) return null;
    return { leida: g.leida, filas: g.filas };
  } catch { return null; }
}
