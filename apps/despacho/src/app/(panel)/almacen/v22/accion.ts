'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { NO_HABILITADA, mensajeError } from '@/lib/errores';

/** Lo único que las pantallas de Almacenes V2.2 pueden pedir. Permisos, saldos y estados los decide la base, no el navegador. */
const LECTURA = ['alm_preparacion_ver', 'alm_jornada_ver', 'alm_kardex', 'alm_cargas', 'alm_carga_lista'] as const;
const ESCRITURA = ['alm_recibir', 'alm_revisar_entrega', 'alm_corregir_entrega', 'alm_transferir', 'alm_confirmar_origen', 'alm_anular', 'alm_reenvasar', 'alm_salida_pedir', 'alm_salida_autorizar', 'alm_salida_entregar', 'alm_preparar', 'alm_preparacion_paso', 'alm_preparacion_liberar', 'alm_peso_autorizar',
  'alm_preparacion_cerrar', 'alm_descargar', 'alm_salida_fisica', 'alm_jornada_abrir', 'alm_lectura', 'alm_hallazgo', 'alm_jornada_cerrar_conteo', 'alm_jornada_terminar', 'alm_tardios_reconocer', 'alm_traslado_verificado', 'alm_ajuste_pedir', 'alm_ajuste_resolver'] as const;
export type FuncionAlmacen = (typeof LECTURA)[number] | (typeof ESCRITURA)[number];
export type RespuestaAlmacen<T = unknown> = { ok: true; datos: T } | { ok: false; mensaje: string; pista?: string };

export async function llamar<T = unknown>(fn: FuncionAlmacen, args: Record<string, unknown>): Promise<RespuestaAlmacen<T>> {
  const escribe = (ESCRITURA as readonly string[]).includes(fn);
  if (!escribe && !(LECTURA as readonly string[]).includes(fn)) return { ok: false, mensaje: 'Actualice la pantalla e inténtelo de nuevo.' };
  const { data, error } = await (await crearClienteServidor()).rpc(fn, args);
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? NO_HABILITADA : mensajeError(error), pista: error.hint ?? undefined };
  if (escribe) for (const r of ['/almacen', '/almacen/existencias', '/almacen/movimientos', '/almacen/inventario', '/lotes/movimientos', '/lotes', '/existencias', '/porteria', '/erp/ventas-locales/carga']) revalidatePath(r);
  return { ok: true, datos: data as T };
}
