import 'server-only';
import type { crearClienteServidor } from './supabase/server';
import type { CandidatoCalidad, LoteAntesDeSalir, LotePorCargar, LotePropio } from './calidadSalidas';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lotes con saldo que Calidad objeta para ese camión o esa venta local. Null si no se pudo leer o la base aún no lo tiene: no significa «ninguno». */
export async function lotesObjetados(supabase: Cliente, destino: { asignacion: string } | { nota: string }): Promise<LotePorCargar[] | null> {
  const { data, error } = await supabase.rpc('calidad_lotes_por_cargar', 'asignacion' in destino ? { p_asignacion: destino.asignacion } : { p_nota: destino.nota });
  return error || !Array.isArray(data) ? null : data as LotePorCargar[];
}

/**
 * De esos lotes, en cuáles trabajó quien mira: no los libera ni los dictamina. Sirve para avisar antes de pulsar; si no se puede leer
 * (o la base aún no lo tiene) queda vacío y la base igual lo impide al guardar.
 */
export async function lotesPropios(supabase: Cliente, lotes: string[], que: 'liberar' | 'dictaminar' | 'excepcion' = 'liberar'): Promise<Map<string, LotePropio>> {
  const por = new Map<string, LotePropio>();
  for (let i = 0; i < lotes.length; i += 300) {
    const { data, error } = await supabase.rpc('calidad_mis_lotes', { p_lotes: lotes.slice(i, i + 300), p_que: que });
    if (error || !Array.isArray(data)) break;
    for (const x of data as LotePropio[]) por.set(x.lote_id, x);
  }
  return por;
}

/** Personas activas con lo que les falta para Calidad. Null si no se pudo leer. */
export async function candidatosCalidad(supabase: Cliente): Promise<CandidatoCalidad[] | null> {
  const { data, error } = await supabase.rpc('calidad_candidatos');
  return error || !Array.isArray(data) ? null : data as CandidatoCalidad[];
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
