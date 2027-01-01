import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Parametro } from '@/lib/calidad';
import { vigentes } from '@/lib/calidadOperativa';
import { lotesPropios } from '@/lib/calidadSalidasServidor';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface PruebaRojoFenol {
  id: string; resultado: string; fotos: string[]; nota: string | null; creado_en: string; usuario: { nombre: string } | null;
  /** Hora real de la toma; null si nadie la anotó. Ausente en una base sin el módulo. */
  tomada_en?: string | null; equipo?: { nombre: string } | null;
  /** Código del lote de silo del que viene la prueba (sacos envasados desde silo); ausente si es del propio lote. */
  origen?: string;
}
export interface AnalisisLote {
  id: string; tipo: 'planta' | 'laboratorio'; laboratorio: string | null; numero_informe: string | null; fecha_muestra: string | null;
  valores: Record<string, number | boolean>; fuera_limite: string[]; fuera_rechazo: string[];
  etapa: 'inicio' | 'medio' | 'final' | null; archivos: string[]; nota: string | null; creado_en: string;
  usuario: { nombre: string } | null;
  /** Código del lote de silo del que viene el análisis (sacos envasados desde silo); ausente si es del propio lote. */
  origen?: string;
}
/** Lote a granel del que salieron los sacos (envasado desde silo): su calidad es la de los sacos. */
export interface OrigenSilo { id: string; codigo: string; estado: string }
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
  const selPruebas = 'id, lote_id, resultado, fotos, nota, creado_en, usuario:usuarios!pruebas_rojo_fenol_registrado_por_fkey(nombre)';
  const selAnalisis = 'id, lote_id, tipo, etapa, laboratorio, numero_informe, fecha_muestra, valores, fuera_limite, fuera_rechazo, archivos, nota, creado_en, usuario:usuarios!analisis_lote_registrado_por_fkey(nombre)';
  const [{ data: parametros }, { data: cambios }, { data: requisitos }, { data: origenesDatos }, propios, ficha] = await Promise.all([
    supabase.from('parametros_analisis').select('*').eq('producto_id', productoId).order('orden').order('nombre'),
    supabase.from('cambios_estado_lote').select('id, estado_anterior, estado_nuevo, motivo, automatico, creado_en, tipo, usuario:usuarios!cambios_estado_lote_registrado_por_fkey(nombre), producto_anterior:productos!cambios_estado_lote_producto_anterior_id_fkey(nombre), producto_nuevo:productos!cambios_estado_lote_producto_nuevo_id_fkey(nombre)')
      .eq('lote_id', loteId).order('creado_en', { ascending: false }),
    supabase.rpc('requisitos_liberar', { p_lote: loteId }),
    // Sacos envasados desde silo: heredan la calidad de su lote de silo (sin la migración 20280229000100, ninguno).
    supabase.rpc('origenes_silo_lote', { p_lote: loteId }),
    // Si quien mira trabajó en este lote, no lo libera: se avisa antes de pulsar.
    lotesPropios(supabase, [loteId]),
    // Con el módulo de Calidad en la base, los registros se cargan allí y las versiones corregidas no se muestran aquí.
    supabase.rpc('calidad_lote_ficha', { p_lote: loteId }),
  ]);
  const origenes = (origenesDatos ?? []) as OrigenSilo[];
  const codigoDe = new Map(origenes.map((o) => [o.id, o.codigo]));
  const modulo = !ficha.error;
  // Sin el módulo no se sabe si la plantilla exige informe externo: se muestra como siempre.
  const externo = (ficha.data as { externo?: boolean } | null)?.externo ?? true;
  // La liberación se conserva; lo que pide revisión antes de un nuevo despacho va aparte.
  const f = ficha.data as { revision?: string | null; revision_impide?: boolean } | null;
  const revision = f?.revision ? { texto: f.revision, impide: !!f.revision_impide } : null;
  const versiones = modulo ? ', corrige_id' : '';
  const ids = [loteId, ...origenes.map((o) => o.id)];
  const [{ data: pruebas }, { data: analisis }] = await Promise.all([
    supabase.from('pruebas_rojo_fenol').select(`${selPruebas}${versiones}${modulo ? ', tomada_en, equipo:equipos_planta(nombre)' : ''}`).in('lote_id', ids).order('creado_en', { ascending: false }),
    supabase.from('analisis_lote').select(`${selAnalisis}${versiones}${modulo ? ', parcial' : ''}`).in('lote_id', ids).order('creado_en', { ascending: false }),
  ]);
  const marcar = <T extends { lote_id?: string; origen?: string }>(x: T): T => {
    const origen = x.lote_id && x.lote_id !== loteId ? codigoDe.get(x.lote_id) : undefined;
    return origen ? { ...x, origen } : x;
  };
  const listaPruebas = vigentes((pruebas ?? []) as unknown as (PruebaRojoFenol & { lote_id: string; corrige_id?: string | null })[]).map(marcar);
  const listaAnalisis = vigentes((analisis ?? []) as unknown as (AnalisisLote & { lote_id: string; corrige_id?: string | null; parcial?: boolean })[]).filter((a) => !a.parcial).map(marcar);
  const rutas = [...listaPruebas.flatMap((p) => p.fotos), ...listaAnalisis.flatMap((a) => a.archivos)];
  const enlaces = new Map<string, string>();
  if (rutas.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    for (const f of firmadas ?? []) if (f.path && f.signedUrl) enlaces.set(f.path, f.signedUrl);
  }
  return {
    parametros: (parametros ?? []) as Parametro[],
    pruebas: listaPruebas as PruebaRojoFenol[],
    analisis: listaAnalisis as AnalisisLote[],
    cambios: (cambios ?? []) as unknown as CambioEstado[],
    requisitos: (requisitos ?? []) as Requisito[],
    origenes,
    propio: propios.get(loteId) ?? null,
    modulo,
    externo,
    revision,
    enlaces,
  };
}
