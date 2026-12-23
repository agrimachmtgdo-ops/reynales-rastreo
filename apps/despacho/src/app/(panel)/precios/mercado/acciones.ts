'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Precios → Mercado: comercial, gerencia o administración marcan como revisado el análisis de la IA. */
export async function revisarAnalisis(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('comentario');
  const comentario = typeof v === 'string' ? v.trim() : '';
  if (comentario.length > 500) return { ok: false, mensaje: 'El comentario admite hasta 500 caracteres.', campo: 'comentario', errorCampo: 'Máximo 500 caracteres.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_revisar_analisis', { p_id: id, p_comentario: comentario || null });
  if (error) {
    const m = error.message.includes('Could not find') || error.message.includes('does not exist')
      ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
      : mensajeError(error);
    return { ok: false, mensaje: m };
  }
  revalidatePath('/precios/mercado');
  return { ok: true, mensaje: 'Análisis marcado como revisado.' };
}

/** Precios → Mercado · Competencia: administración o gerencia asignan exportador y tipo a una marca nueva. */
export async function clasificarMarca(marca: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const ex = f.get('exportador');
  const exportador = typeof ex === 'string' ? ex.trim() : '';
  const tp = f.get('tipo');
  const tipo = typeof tp === 'string' ? tp : '';
  if (!exportador) return { ok: false, mensaje: 'Indique el exportador.', campo: 'exportador', errorCampo: 'Obligatorio.' };
  if (exportador.length > 80) return { ok: false, mensaje: 'El exportador admite hasta 80 caracteres.', campo: 'exportador', errorCampo: 'Máximo 80 caracteres.' };
  if (!['exportador', 'propia', 'marca_producto', 'por_confirmar'].includes(tipo)) return { ok: false, mensaje: 'Elija el tipo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_clasificar_marca', {
    p_marca: marca, p_exportador: exportador, p_tipo: tipo, p_confirmada: tipo !== 'por_confirmar',
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/precios/mercado');
  return { ok: true, mensaje: `«${marca}» quedó como ${exportador}.` };
}
