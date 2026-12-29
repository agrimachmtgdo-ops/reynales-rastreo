import 'server-only';
import type { crearClienteServidor } from './supabase/server';
import type { LoteAntesDeSalir, LotePorCargar } from './calidadSalidas';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lotes con saldo que Calidad objeta para ese camión o esa venta local. Null si no se pudo leer o la base aún no lo tiene: no significa «ninguno». */
export async function lotesObjetados(supabase: Cliente, destino: { asignacion: string } | { nota: string }): Promise<LotePorCargar[] | null> {
  const { data, error } = await supabase.rpc('calidad_lotes_por_cargar', 'asignacion' in destino ? { p_asignacion: destino.asignacion } : { p_nota: destino.nota });
  return error || !Array.isArray(data) ? null : data as LotePorCargar[];
}

/** Lo que Calidad objeta de camiones y ventas locales ya cargados, por su id. Null si no se pudo leer. */
export async function objecionesAntesDeSalir(supabase: Cliente, asignaciones: string[], notas: string[] = []): Promise<Map<string, LoteAntesDeSalir[]> | null> {
  const por = new Map<string, LoteAntesDeSalir[]>();
  for (let i = 0; i < Math.max(asignaciones.length, notas.length); i += 200) {
    const { data, error } = await supabase.rpc('calidad_antes_de_salir', { p_asignaciones: asignaciones.slice(i, i + 200), p_notas: notas.slice(i, i + 200) });
    if (error || !Array.isArray(data)) return null;
    for (const x of data as LoteAntesDeSalir[]) {
      const id = (x.asignacion_id ?? x.nota_id)!;
      por.set(id, [...(por.get(id) ?? []), x]);
    }
  }
  return por;
}
