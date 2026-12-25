import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { AlcanceLote, CasoCalidad } from './noConforme';

/** Casos y alcance de un lote. Null si la base todavía no tiene la función: la ficha se ve como antes. */
export async function cargarNoConforme(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, loteId: string) {
  const [{ data: casos, error }, { data: alcance }] = await Promise.all([
    supabase.rpc('calidad_casos_lote', { p_lote: loteId }), supabase.rpc('calidad_alcance_lote', { p_lote: loteId })]);
  if (error || !casos || !alcance) return null;
  const lista = casos as CasoCalidad[], rutas = lista.flatMap((c) => [...c.evidencias, ...c.evidencias_cierre]), enlaces = new Map<string, string>();
  if (rutas.length) {
    const { data } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    for (const f of data ?? []) if (f.path && f.signedUrl) enlaces.set(f.path, f.signedUrl);
  }
  return { casos: lista, alcance: alcance as AlcanceLote, enlaces };
}
