'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Módulo Precios · fase 2: propuestas del comercial y su respuesta (aprobar o devolver). */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** Acepta «395», «395,50» o «1.395,50». */
const numero = (v: string | null): number | null => {
  if (!v) return null;
  const n = Number(v.includes(',') ? v.replace(/\./g, '').replace(',', '.') : v);
  return Number.isFinite(n) ? n : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));
const refrescar = () => {
  revalidatePath('/precios');
  revalidatePath('/');
};

/** El comercial propone un precio con su motivo. */
export async function proponerPrecio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = texto(f, 'producto');
  const incoterm = texto(f, 'incoterm');
  const lugar = texto(f, 'lugar');
  const lista = numero(texto(f, 'lista'));
  const piso = numero(texto(f, 'piso'));
  const desde = texto(f, 'desde');
  const hasta = texto(f, 'hasta');
  const motivo = texto(f, 'nota');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto', errorCampo: 'Dato obligatorio.' };
  if (!incoterm) return { ok: false, mensaje: 'Elija el Incoterm.', campo: 'incoterm', errorCampo: 'Dato obligatorio.' };
  if (!lugar) return { ok: false, mensaje: 'Elija el lugar de entrega.', campo: 'lugar', errorCampo: 'Dato obligatorio.' };
  if (lista == null && piso == null) return { ok: false, mensaje: 'Anote el precio de lista o el piso.', campo: 'lista', errorCampo: 'Anote al menos uno.' };
  if (!desde) return { ok: false, mensaje: 'Anote desde qué fecha regiría.', campo: 'desde', errorCampo: 'Dato obligatorio.' };
  if (!motivo) return { ok: false, mensaje: 'Anote el motivo de la propuesta.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('proponer_precio', {
    p_producto: producto, p_incoterm: incoterm, p_lugar: lugar, p_lista: lista, p_piso: piso, p_desde: desde, p_hasta: hasta, p_motivo: motivo,
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Propuesta enviada. Administración o gerencia la aprueba o la devuelve.' };
}

/** Aprueba o devuelve una propuesta (administración o gerencia). Devolver pide comentario. */
export async function responderPropuesta(id: string, decision: 'aprobar' | 'devolver', comentario: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const c = comentario.trim();
  if (decision === 'devolver' && c.length < 3) return { ok: false, mensaje: 'Escriba por qué la devuelve.', campo: 'comentario', errorCampo: 'Dato obligatorio para devolver.' };
  const { error } = decision === 'aprobar'
    ? await supabase.rpc('aprobar_propuesta_precio', { p_id: id, p_comentario: c || null })
    : await supabase.rpc('devolver_propuesta_precio', { p_id: id, p_comentario: c });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: decision === 'aprobar' ? 'Precio aprobado: ya está en la lista.' : 'Propuesta devuelta con su comentario.' };
}

/** Quien propuso la retira mientras sigue pendiente. */
export async function retirarPropuesta(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('retirar_propuesta_precio', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Propuesta retirada.' };
}
