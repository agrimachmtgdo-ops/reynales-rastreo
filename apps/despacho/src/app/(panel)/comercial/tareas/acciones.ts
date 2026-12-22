'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { deCampoLocal } from '@/lib/tareas';
import { mensajeError } from '@/lib/errores';

/** Tareas de seguimiento (W3c): todo pasa por las funciones tarea_* de la base, que revisan el acceso. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));
const refrescar = (prospecto?: string | null) => {
  revalidatePath('/comercial/tareas');
  revalidatePath('/comercial/prospectos');
  if (prospecto) revalidatePath(`/comercial/prospectos/${prospecto}`);
};

/** «Nueva tarea» (en Mis tareas o en la ficha del prospecto). */
export async function crearTarea(_: Resultado | null, f: FormData): Promise<Resultado> {
  const titulo = texto(f, 'titulo');
  if (!titulo) return { ok: false, mensaje: 'Escriba qué hay que hacer.', campo: 'titulo', errorCampo: 'Dato obligatorio.' };
  const vence = deCampoLocal(texto(f, 'vence_en'));
  if (!vence) return { ok: false, mensaje: 'Indique para cuándo es la tarea.', campo: 'vence_en', errorCampo: 'Fecha y hora.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_guardar', {
    p_id: null,
    p_datos: {
      titulo, detalle: texto(f, 'detalle'), vence_en: vence, responsable_id: texto(f, 'responsable_id'),
      prospecto_id: texto(f, 'prospecto_id'), cliente_id: texto(f, 'cliente_id'), conversacion_id: texto(f, 'conversacion_id'),
    },
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(texto(f, 'prospecto_id'));
  return { ok: true, mensaje: 'Tarea guardada.' };
}

/** Panel «¿Qué pasó?»: resultado y, si se indica, el siguiente paso. */
export async function marcarHecha(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  if (!id) return { ok: false, mensaje: 'Falta la tarea.' };
  const resultado = texto(f, 'resultado');
  if (!resultado) return { ok: false, mensaje: 'Anote qué pasó.', campo: 'resultado', errorCampo: 'Dato obligatorio.' };
  const sinSiguiente = f.get('sin_siguiente') === 'si';
  const siguiente = sinSiguiente ? null : texto(f, 'siguiente_titulo');
  const cuando = sinSiguiente ? null : deCampoLocal(texto(f, 'siguiente_vence'));
  if (!sinSiguiente && (!siguiente || !cuando)) {
    return siguiente
      ? { ok: false, mensaje: 'Indique cuándo es el siguiente paso, o elija «Sin siguiente».', campo: 'siguiente_vence', errorCampo: 'Fecha y hora.' }
      : { ok: false, mensaje: 'Escriba el siguiente paso, o elija «Sin siguiente».', campo: 'siguiente_titulo', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_hecha', {
    p_id: id, p_resultado: resultado, p_siguiente_titulo: siguiente, p_siguiente_vence: cuando,
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(texto(f, 'prospecto_id'));
  return { ok: true, mensaje: siguiente ? 'Hecha. El siguiente paso quedó en su lista.' : 'Hecha.' };
}

/** «Posponer 1 h» (lista y aviso del panel). */
export async function posponerTarea(f: FormData): Promise<void> {
  const id = texto(f, 'id');
  if (!id) return;
  const minutos = Number(texto(f, 'minutos') ?? '60');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_posponer', { p_id: id, p_minutos: Number.isFinite(minutos) ? minutos : 60 });
  if (error) throw new Error(mensajeError(error));
  refrescar(texto(f, 'prospecto_id'));
}

/** Posponer desde el aviso del panel (componente de cliente). */
export async function posponerDesdeAviso(id: string): Promise<void> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_posponer', { p_id: id, p_minutos: 60 });
  if (error) throw new Error(mensajeError(error));
  refrescar();
}

export async function cancelarTarea(f: FormData): Promise<void> {
  const id = texto(f, 'id');
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_cancelar', { p_id: id, p_motivo: texto(f, 'motivo') });
  if (error) throw new Error(mensajeError(error));
  refrescar(texto(f, 'prospecto_id'));
}

/** El aviso del panel ya sonó: no vuelve a sonar. */
export async function tareaAvisada(id: string): Promise<void> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('tarea_avisada', { p_id: id });
  if (error) console.error(`No se marcó la tarea como avisada: ${mensajeError(error)}`);
}
