import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Parametro } from '@/lib/calidad';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface PruebaRojoFenol { id: string; resultado: string; fotos: string[]; nota: string | null; creado_en: string; usuario: { nombre: string } | null }
export interface AnalisisLote {
  id: string; tipo: 'planta' | 'laboratorio'; laboratorio: string | null; numero_informe: string | null; fecha_muestra: string | null;
  valores: Record<string, number | boolean>; fuera_limite: string[]; fuera_rechazo: string[];
  etapa: 'inicio' | 'medio' | 'final' | null; archivos: string[]; nota: string | null; creado_en: string;
  usuario: { nombre: string } | null;
}
export interface CambioEstado {
  id: string; estado_anterior: string; estado_nuevo: string; motivo: string | null; automatico: boolean; creado_en: string; usuario: { nombre: string } | null;
  /** Fase 2b: «reclasificacion» cuando el lote pasó a otra clase de tamaño. */
  tipo?: 'estado' | 'reclasificacion';
  producto_anterior?: { nombre: string } | null;
  producto_nuevo?: { nombre: string } | null;
}
export interface Requisito { requisito: string; cumple: boolean; exige_motivo: boolean }

/**
 * Todo lo de calidad de un lote, con enlaces firmados (30 min) para ver fotos y certificados.
 * productoId es el de la plantilla: el producto base si el lote es de una variante (C-1, C-2…).
 */
export async function cargarCalidad(supabase: Cliente, loteId: string, productoId: string) {
  const [{ data: parametros }, { data: pruebas }, { data: analisis }, { data: cambios }, { data: requisitos }] = await Promise.all([
    supabase.from('parametros_analisis').select('*').eq('producto_id', productoId).order('orden').order('nombre'),
    supabase.from('pruebas_rojo_fenol').select('id, resultado, fotos, nota, creado_en, usuario:usuarios!pruebas_rojo_fenol_registrado_por_fkey(nombre)')
      .eq('lote_id', loteId).order('creado_en', { ascending: false }),
    supabase.from('analisis_lote').select('id, tipo, etapa, laboratorio, numero_informe, fecha_muestra, valores, fuera_limite, fuera_rechazo, archivos, nota, creado_en, usuario:usuarios!analisis_lote_registrado_por_fkey(nombre)')
      .eq('lote_id', loteId).order('creado_en', { ascending: false }),
    supabase.from('cambios_estado_lote').select('id, estado_anterior, estado_nuevo, motivo, automatico, creado_en, tipo, usuario:usuarios!cambios_estado_lote_registrado_por_fkey(nombre), producto_anterior:productos!cambios_estado_lote_producto_anterior_id_fkey(nombre), producto_nuevo:productos!cambios_estado_lote_producto_nuevo_id_fkey(nombre)')
      .eq('lote_id', loteId).order('creado_en', { ascending: false }),
    supabase.rpc('requisitos_liberar', { p_lote: loteId }),
  ]);
  const listaPruebas = (pruebas ?? []) as unknown as PruebaRojoFenol[];
  const listaAnalisis = (analisis ?? []) as unknown as AnalisisLote[];
  const rutas = [...listaPruebas.flatMap((p) => p.fotos), ...listaAnalisis.flatMap((a) => a.archivos)];
  const enlaces = new Map<string, string>();
  if (rutas.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    for (const f of firmadas ?? []) if (f.path && f.signedUrl) enlaces.set(f.path, f.signedUrl);
  }
  return {
    parametros: (parametros ?? []) as Parametro[],
    pruebas: listaPruebas,
    analisis: listaAnalisis,
    cambios: (cambios ?? []) as unknown as CambioEstado[],
    requisitos: (requisitos ?? []) as Requisito[],
    enlaces,
  };
}
