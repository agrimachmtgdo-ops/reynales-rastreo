import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { leerMetas, type MetasPorLinea, type ValoresMetas } from './resumenProduccion';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface CambioMetas {
  en: string; por: string | null; antes: Partial<ValoresMetas> | null; despues: Partial<ValoresMetas>;
  capacidad_antes: number | null; capacidad_despues: number | null; motivo: string;
}
export interface LineaMetas {
  linea_id: string; linea: string; codigo: string | null; estimado: boolean;
  capacidad_kg_h: number | null; capacidad_de_equipos: boolean; factor_en_uso: number | null;
  valores: Partial<ValoresMetas> | null; actualizado_en: string | null; actualizado_por: string | null;
  historial: CambioMetas[];
}

/**
 * P4 · metas y umbrales por línea (metas_produccion). Si la base aún no tiene la función (migración sin aplicar),
 * todas las líneas usan las metas del plan y nadie las edita.
 */
export async function cargarMetasProduccion(supabase: Cliente): Promise<{ porLinea: MetasPorLinea; lineas: LineaMetas[]; puedeEditar: boolean; disponible: boolean; error: { code?: string; message?: string } | null }> {
  const { data, error } = await supabase.rpc('metas_produccion');
  if (error || !data) return { porLinea: {}, lineas: [], puedeEditar: false, disponible: false, error };
  const d = data as { puede_editar: boolean; lineas: LineaMetas[] };
  const porLinea: MetasPorLinea = {};
  for (const l of d.lineas ?? []) porLinea[l.linea_id] = leerMetas(l.valores);
  return { porLinea, lineas: d.lineas ?? [], puedeEditar: !!d.puede_editar, disponible: true, error: null };
}
