'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { NO_HABILITADA, mensajeError } from '@/lib/errores';

/** Lo único que las pantallas de Análisis pueden pedir. Permisos, vigencia, estado y versión los decide la base, no el navegador. */
const LECTURA = ['ana_actividad', 'ana_responsables', 'ana_certificado_ver', 'ana_expediente', 'ana_buscar_lotes', 'ana_lote', 'ana_ingresos'] as const;
const ESCRITURA = ['ana_recepcion_evaluar', 'ana_proceso_registrar', 'ana_analisis_planta', 'ana_muestra_registrar', 'ana_envio_registrar', 'ana_informe_registrar', 'ana_informe_validar', 'ana_dictaminar', 'ana_revisar_liberacion', 'ana_fracciones_registrar', 'ana_fraccion_dictaminar',
  'ana_fracciones_retirar', 'ana_certificado_emitir', 'ana_certificado_anular', 'ana_nota_agregar', 'ana_ficha_borrador', 'ana_ficha_guardar', 'ana_ficha_simular', 'ana_ficha_validar', 'ana_ficha_decidir', 'ana_ficha_descartar',
  // Reglas vigentes de Control en proceso, que Análisis reutiliza sin cambiarlas.
  'calidad_cerrar_desviacion', 'calidad_seguir_desviacion', 'calidad_vincular_muestras', 'calidad_revisar_faltantes'] as const;
export type FuncionAnalisis = (typeof LECTURA)[number] | (typeof ESCRITURA)[number];
export type RespuestaAnalisis<T = unknown> = { ok: true; datos: T } | { ok: false; mensaje: string };

export async function llamar<T = unknown>(fn: FuncionAnalisis, args: Record<string, unknown>): Promise<RespuestaAnalisis<T>> {
  const escribe = (ESCRITURA as readonly string[]).includes(fn);
  if (!escribe && !(LECTURA as readonly string[]).includes(fn)) return { ok: false, mensaje: 'Actualice la pantalla e inténtelo de nuevo.' };
  const { data, error } = await (await crearClienteServidor()).rpc(fn, args);
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? NO_HABILITADA : mensajeError(error) };
  if (escribe) for (const r of ['/calidad', '/lotes', '/planta', '/produccion/recepciones']) revalidatePath(r, 'layout');
  return { ok: true, datos: data as T };
}

export interface Actividad { en: string; usuario: string | null; que: string; detalle: string | null; lote_id: string | null; referencia: string | null; bloque: number; kg: number | null }
/** Actividad reciente, general o de un lote, con el nombre de quien registró. */
export async function actividad(lote: string | null): Promise<RespuestaAnalisis<Actividad[]>> {
  const s = await crearClienteServidor();
  const [a, r] = await Promise.all([s.rpc('ana_actividad', { p_lote: lote, p_limite: 200 }), s.rpc('ana_responsables')]);
  if (a.error) return { ok: false, mensaje: mensajeError(a.error) };
  const n = new Map(((r.data ?? []) as { id: string; nombre: string }[]).map((u) => [u.id, u.nombre]));
  return { ok: true, datos: ((a.data ?? []) as Actividad[]).map((x) => ({ ...x, usuario: x.usuario ? n.get(x.usuario) ?? null : null })) };
}

/** Enlace firmado (30 min) de un respaldo. */
export async function enlaceRespaldo(ruta: string): Promise<string | null> {
  const { data } = await (await crearClienteServidor()).storage.from('documentos').createSignedUrl(ruta, 1800);
  return data?.signedUrl ?? null;
}
