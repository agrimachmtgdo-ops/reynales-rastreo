import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_CIERRE, SELECT_INSPECCION, SELECT_PRECINTO, type CierreCarga, type Inspeccion, type Precinto } from './inspeccion';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Inspecciones (más reciente primero, con enlaces temporales a las fotos) y datos de cierre
 * de carga de los camiones indicados.
 */
export async function cargarInspecciones(supabase: Cliente, ids: string[]) {
  if (ids.length === 0) {
    return { inspecciones: [] as Inspeccion[], cierres: [] as CierreCarga[], obligatoria: false, precintos: [] as Precinto[], enlaces: {} as Record<string, string> };
  }
  const [{ data: insp }, { data: cierresData }, { data: config }, { data: precintosData }] = await Promise.all([
    supabase.from('inspecciones_camion').select(SELECT_INSPECCION).in('asignacion_id', ids).order('realizada_en', { ascending: false }),
    supabase.from('asignaciones').select(SELECT_CIERRE).in('id', ids),
    supabase.from('configuracion').select('valor').eq('clave', 'inspeccion_obligatoria').maybeSingle(),
    supabase.from('precintos').select(SELECT_PRECINTO).in('asignacion_id', ids).order('creado_en'),
  ]);
  const inspecciones = (insp ?? []) as unknown as Inspeccion[];
  const cierres = (cierresData ?? []) as unknown as CierreCarga[];
  // Enlaces temporales: fotos de la inspección, del cierre y del carnet en puerta.
  const rutas = [
    ...inspecciones.flatMap((i) => i.fotos),
    ...cierres.flatMap((c) => [...(c.fotos_precinto ?? []), ...(c.fotos_carga ?? []), ...(c.identidad_foto ? [c.identidad_foto] : [])]),
  ];
  const enlaces: Record<string, string> = {};
  if (rutas.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    for (const f of firmadas ?? []) if (f.path && f.signedUrl) enlaces[f.path] = f.signedUrl;
    for (const i of inspecciones) i.enlaces = i.fotos.map((r) => enlaces[r] ?? null);
  }
  const valor = (config as { valor: unknown } | null)?.valor;
  return {
    inspecciones,
    cierres,
    obligatoria: valor === true || valor === 'true',
    precintos: (precintosData ?? []) as unknown as Precinto[],
    enlaces,
  };
}
