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

/** Igual que todasLasFilas, con la forma { data, error } de una consulta común: reemplaza a un «.limit(n)». */
export async function completas<T>(
  consulta: (desde: number, hasta: number) => PromiseLike<{ data: T[] | null; error: { message: string; code?: string } | null }>,
): Promise<{ data: T[] | null; error: { message: string; code?: string } | null }> {
  const r = await todasLasFilas(consulta);
  return r.error ? { data: null, error: { message: r.error, code: r.codigo } } : { data: r.filas, error: null };
}
