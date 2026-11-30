import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_PRUEBA, type PruebaEntrega } from './entrega';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Pruebas de entrega de los camiones indicados, con enlaces temporales a las fotos ya subidas.
 * Devuelve null si la base aún no tiene la prueba de entrega (migración sin aplicar).
 */
export async function cargarPruebas(supabase: Cliente, ids: string[]): Promise<PruebaEntrega[] | null> {
  if (ids.length === 0) return [];
  const { data, error } = await supabase.from('pruebas_entrega').select(SELECT_PRUEBA).in('asignacion_id', ids);
  if (error) return null;
  const pruebas = (data ?? []) as unknown as PruebaEntrega[];
  // Fotos borradas por el plazo de conservación (migración 20270104000100; si aún no está, se ignora).
  const { data: borradas } = await supabase.from('pruebas_entrega').select('id, fotos_borradas_en').in('asignacion_id', ids).not('fotos_borradas_en', 'is', null);
  const borradaEn = new Map(((borradas ?? []) as { id: string; fotos_borradas_en: string }[]).map((b) => [b.id, b.fotos_borradas_en]));
  for (const p of pruebas) p.fotos_borradas_en = borradaEn.get(p.id) ?? null;
  const rutas = pruebas.filter((p) => !p.fotos_borradas_en).flatMap((p) => p.fotos_subidas ?? []);
  if (rutas.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    const enlace = new Map((firmadas ?? []).map((f) => [f.path, f.signedUrl]));
    for (const p of pruebas) {
      p.enlaceGuia = p.foto_guia ? enlace.get(p.foto_guia) ?? null : null;
      p.enlacesNovedad = (p.fotos_novedad ?? []).map((r) => enlace.get(r) ?? null);
    }
  }
  return pruebas;
}
