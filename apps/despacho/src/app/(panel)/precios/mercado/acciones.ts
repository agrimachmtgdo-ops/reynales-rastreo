'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Precios → Mercado: comercial, gerencia o administración marcan como revisado el análisis de la IA. */
export async function revisarAnalisis(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('comentario');
  const comentario = typeof v === 'string' ? v.trim() : '';
  if (comentario.length > 500) return { ok: false, mensaje: 'El comentario admite hasta 500 caracteres.', campo: 'comentario', errorCampo: 'Máximo 500 caracteres.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_revisar_analisis', { p_id: id, p_comentario: comentario || null });
  if (error) {
    const m = error.message.includes('Could not find') || error.message.includes('does not exist')
      ? 'Falta aplicar en Supabase la migración del análisis de mercado (M2).'
      : error.message;
    return { ok: false, mensaje: m };
  }
  revalidatePath('/precios/mercado');
  return { ok: true, mensaje: 'Análisis marcado como revisado.' };
}
