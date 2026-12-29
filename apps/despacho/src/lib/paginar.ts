import { detalleError } from './errores.ts';

/**
 * Lee todas las filas de una consulta en páginas de 1.000, que es el tope de filas por consulta
 * de la base (max_rows). Sin esto, una consulta grande se corta en silencio y el reporte sale
 * con datos de menos. La consulta debe tener un orden fijo para que las páginas no se repitan.
 */
export async function todasLasFilas<T>(
  consulta: (desde: number, hasta: number) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>,
  pagina = 1000,
): Promise<{ filas: T[]; error?: string; codigo?: string }> {
  const filas: T[] = [];
  for (let desde = 0; ; desde += pagina) {
    const { data, error } = await consulta(desde, desde + pagina - 1);
    if (error) return { filas, error: detalleError(error), codigo: error.code };
    filas.push(...(data ?? []));
    if (!data || data.length < pagina) return { filas };
  }
}

/**
 * Como completas, para filtrar por una lista de identificadores (`.in(...)`): la reparte en grupos de 200, porque con más
 * la dirección de la consulta se pasa del largo que acepta el servidor y no vuelve ninguna fila.
 */
export async function completasDe<T>(
  ids: string[],
  consulta: (grupo: string[], desde: number, hasta: number) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>,
  grupo = 200,
): Promise<{ data: T[] | null; error: { message: string; code?: string } | null }> {
  const unicos = [...new Set(ids)];
  const filas: T[] = [];
  for (let i = 0; i < unicos.length; i += grupo) {
    const r = await completas<T>((d, h) => consulta(unicos.slice(i, i + grupo), d, h));
    if (r.error) return { data: null, error: r.error };
    for (const f of r.data ?? []) filas.push(f);
  }
  return { data: filas, error: null };
}

/** Igual que todasLasFilas, con la forma { data, error } de una consulta común: reemplaza a un «.limit(n)». */
export async function completas<T>(
  consulta: (desde: number, hasta: number) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>,
): Promise<{ data: T[] | null; error: { message: string; code?: string } | null }> {
  const r = await todasLasFilas(consulta);
  return r.error ? { data: null, error: { message: r.error, code: r.codigo } } : { data: r.filas, error: null };
}

/**
 * Una lista de la base (función que devuelve filas) entera, en páginas y de lo más nuevo a lo más viejo por esas columnas: la
 * base corta cada consulta en 1.000. `primero` pone adelante esos estados, como los ordena la propia función.
 */
export async function completasRpc(
  supabase: { rpc: (funcion: string, datos?: object) => unknown }, funcion: string, datos: object = {},
  { orden = ['numero'], primero = [] }: { orden?: string[]; primero?: string[] } = {},
): Promise<{ data: unknown[] | null; error: { message: string; code?: string } | null }> {
  type Consulta = { order: (c: string, o?: { ascending: boolean }) => Consulta; range: (d: number, h: number) => PromiseLike<{ data: unknown[] | null; error: { message: string; code?: string } | null }> };
  const r = await completas((d, h) => orden.reduce((q, c) => q.order(c, { ascending: false }), supabase.rpc(funcion, datos) as Consulta).order('id').range(d, h));
  if (!r.data || primero.length === 0) return r;
  const lugar = (f: unknown) => { const i = primero.indexOf((f as { estado: string }).estado); return i < 0 ? primero.length : i; };
  return { data: [...r.data].sort((a, b) => lugar(a) - lugar(b)), error: null };
}

/**
 * Para un archivo que se entrega: todas las filas o un error, nunca una parte. Compara lo leído con el conteo de la base; si
 * entró o salió una fila entre una página y otra, lee de nuevo una vez y, si sigue sin cuadrar, lo dice.
 */
export async function exactamenteTodas<T extends { id: string }>(
  consulta: (desde: number, hasta: number) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>,
  contar: () => PromiseLike<{ count?: number | null; error: { message: string; code?: string } | null }>,
): Promise<{ filas: T[]; error?: string; codigo?: string }> {
  for (let intento = 0; intento < 2; intento++) {
    const r = await todasLasFilas(consulta);
    if (r.error) return { filas: [], error: r.error, codigo: r.codigo };
    const { count, error } = await contar();
    if (error) return { filas: [], error: detalleError(error), codigo: error.code };
    if (count === r.filas.length && new Set(r.filas.map((f) => f.id)).size === count) return r;
  }
  return { filas: [], error: 'La lista cambió mientras se leía y no se puede asegurar que esté completa. Vuelva a intentarlo.' };
}
