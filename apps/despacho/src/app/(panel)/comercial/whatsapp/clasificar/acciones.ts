'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { paisDe } from '@/lib/whatsapp';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Clasificar conversaciones (W3b): una por una; al terminar vuelve a la pantalla con la siguiente. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));

/** Vuelve a Clasificar conservando las saltadas; con error, lo muestra arriba. */
function volver(f: FormData, error?: string): never {
  revalidatePath('/comercial/whatsapp');
  revalidatePath('/comercial/whatsapp/clasificar');
  const q = new URLSearchParams();
  const saltar = texto(f, 'saltar');
  if (saltar) q.set('saltar', saltar);
  if (error) q.set('error', error.slice(0, 200));
  else q.set('hecho', texto(f, 'hecho') ?? 'Listo.');
  redirect(`/comercial/whatsapp/clasificar${q.size ? `?${q}` : ''}`);
}

/** Proveedor, interno u otro; o cliente con el cliente elegido. */
export async function clasificar(f: FormData): Promise<void> {
  const conv = texto(f, 'conversacion');
  const tipo = texto(f, 'tipo');
  if (!conv || !tipo) volver(f, 'Falta la conversación o el tipo.');
  const cliente = texto(f, 'cliente');
  if (tipo === 'cliente' && !cliente) volver(f, 'Elija el cliente.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_clasificar', { p_conversacion: conv, p_tipo: tipo, p_cliente: tipo === 'cliente' ? cliente : null });
  volver(f, error ? amable(error.message) : undefined);
}

/** Prospecto: crea la ficha con el número y el país del número (se completa después en Prospectos). */
export async function clasificarProspecto(f: FormData): Promise<void> {
  const conv = texto(f, 'conversacion');
  if (!conv) volver(f, 'Falta la conversación.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('prospecto_guardar', {
    p_id: null, p_datos: { conversacion_id: conv, pais: paisDe(texto(f, 'telefono')), origen: 'whatsapp' },
  });
  if (!error) revalidatePath('/comercial/prospectos');
  volver(f, error ? amable(error.message) : undefined);
}

export async function archivar(f: FormData): Promise<void> {
  const conv = texto(f, 'conversacion');
  if (!conv) volver(f, 'Falta la conversación.');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_archivar', { p_conversacion: conv });
  volver(f, error ? amable(error.message) : undefined);
}

/** «Revisar y archivar»: solo administración y gerencia, después de confirmar en pantalla. */
export async function archivarInactivas(_: Resultado | null, _f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('wa_archivar_inactivas');
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/comercial/whatsapp');
  revalidatePath('/comercial/whatsapp/clasificar');
  const n = Number(data ?? 0);
  return { ok: true, mensaje: n === 1 ? '1 conversación archivada.' : `${n} conversaciones archivadas.` };
}
