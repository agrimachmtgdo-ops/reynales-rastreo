import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { METAS_POR_DEFECTO, type Metas } from './metas';

/** Lee las metas; si la base aún no tiene la función, usa las de siempre (y lo indica). */
export async function cargarMetas(): Promise<{ metas: Metas; editables: boolean }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('metas_reportes');
  if (error || !data) return { metas: METAS_POR_DEFECTO, editables: false };
  const d = data as Partial<Record<keyof Metas, number | string>>;
  const n = (k: keyof Metas) => (d[k] == null || !Number.isFinite(Number(d[k])) ? METAS_POR_DEFECTO[k] : Number(d[k]));
  return { metas: { otif_pct: n('otif_pct'), puntualidad_pct: n('puntualidad_pct'), expedientes_pct: n('expedientes_pct'), senal_pct: n('senal_pct') }, editables: true };
}
