'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/**
 * Panel «Mercado» (Etapa 1): el vendedor confirma que la conversación es de un importador de la SUNAT.
 * El RUC queda en el prospecto de la conversación (se crea si no existe). No toca la conversación ni las solicitudes.
 */
export async function unirImportador(conversacion: string, ruc: string, _: Resultado | null, _f: FormData): Promise<Resultado> {
  if (!conversacion || !/^\d{8,15}$/.test(ruc)) return { ok: false, mensaje: 'Falta la conversación o el RUC.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_unir_importador', { p_conversacion: conversacion, p_ruc: ruc });
  if (error) {
    const falta = error.message.includes('Could not find') || error.message.includes('does not exist');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath('/comercial/whatsapp');
  return { ok: true, mensaje: `RUC ${ruc} anotado en el prospecto de la conversación.` };
}
