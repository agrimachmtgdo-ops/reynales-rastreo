'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' ? v.trim() : '';
};

/** R3a: logística, gerencia o el administrador confirman quién responde por una novedad. */
export async function fijarResponsableNovedad(_: Resultado | null, f: FormData): Promise<Resultado> {
  const responsable = texto(f, 'responsable');
  const sugerido = texto(f, 'sugerido') || 'por_determinar';
  const motivo = texto(f, 'motivo') || null;
  if (!responsable) return { ok: false, mensaje: 'Elija quién responde.', campo: 'responsable', errorCampo: 'Elija una opción.' };
  if (responsable !== sugerido && (!motivo || motivo.length < 5))
    return { ok: false, mensaje: 'Escriba el motivo: eligió un responsable distinto del sugerido.', campo: 'motivo', errorCampo: 'Explique el cambio (al menos 5 letras).' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_responsable_novedad', {
    p_origen: texto(f, 'origen'), p_asignacion: texto(f, 'asignacion'), p_responsable: responsable, p_motivo: motivo,
  });
  if (error) {
    if (error.message.includes('Could not find the function')) return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    return { ok: false, mensaje: mensajeError(error) };
  }
  const mision = texto(f, 'mision');
  if (mision) revalidatePath(`/misiones/${mision}`);
  revalidatePath('/reportes/transportistas/novedades');
  revalidatePath('/reportes/transportistas');
  return { ok: true, mensaje: 'Responsable guardado.' };
}
