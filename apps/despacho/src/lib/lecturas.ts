import { registrarTecnico } from './errores.ts';

/**
 * Lecturas fallidas de una página. Muchas pantallas leen varias fuentes a la vez y siguen con lo que respondió: si una
 * falla, su lista queda vacía. Aquí se anota cada falla para avisar que «vacío» no significa «no hay» ni «autorizado».
 */
export interface Lecturas { enCurso: number; codigos: string[] }
export const nuevasLecturas = (): Lecturas => ({ enCurso: 0, codigos: [] });

/**
 * Respuestas que son una decisión de la base y no un corte: sin permiso, función o tabla que no existe en esta base,
 * fila única que no existe y reglas del negocio (el mensaje propio lo muestra cada pantalla).
 */
const RESPUESTAS_NORMALES = /^(42501|42883|42P01|PGRST202|PGRST205|PGRST116|P0001|P0002|22\w{3}|23\w{3})$/;

/** ¿La respuesta es una consulta que no se pudo completar (corte, tiempo agotado, sesión vencida, error interno)? */
export function esFallaDeLectura(estado: number, codigo: string | null | undefined): boolean {
  if (estado < 400) return false;
  if (codigo) return !RESPUESTAS_NORMALES.test(codigo);
  // Sin cuerpo (consultas HEAD de conteo): solo se sabe el estado.
  // 413, 414 y 431: la consulta no entró por su largo, así que tampoco hubo respuesta.
  return estado >= 500 || [401, 408, 413, 414, 429, 431].includes(estado);
}

/** Envuelve `fetch` y anota en `lecturas` cada consulta a la base que no se pudo completar. No cambia la respuesta. */
export function vigilarLecturas(lecturas: Lecturas, base: typeof fetch = fetch): typeof fetch {
  return async (entrada, opciones) => {
    const url = String(entrada instanceof Request ? entrada.url : entrada);
    if (!url.includes('/rest/v1/')) return base(entrada, opciones);
    lecturas.enCurso += 1;
    try {
      const r = await base(entrada, opciones);
      if (!r.ok) {
        const cuerpo = (await r.clone().json().catch(() => null)) as { code?: string; message?: string } | null;
        if (esFallaDeLectura(r.status, cuerpo?.code)) lecturas.codigos.push(registrarTecnico('lectura', { code: cuerpo?.code ?? String(r.status), message: cuerpo?.message ?? `HTTP ${r.status}` }));
      }
      return r;
    } catch (e) {
      lecturas.codigos.push(registrarTecnico('lectura', { message: e instanceof Error ? e.message : String(e) }));
      throw e;
    } finally {
      lecturas.enCurso -= 1;
    }
  };
}

export const TEXTO_LECTURA_INCOMPLETA =
  'Parte de la información no se pudo leer. Lo que no aparece aquí no significa que no haya deudas, obligaciones o avisos pendientes, ni que algo esté autorizado.';
