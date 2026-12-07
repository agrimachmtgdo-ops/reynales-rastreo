'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { normalizarTelefonoContacto } from '@/lib/telefonoContacto';

/** Contactos del cliente (W3b): pasan por cliente_contacto_guardar / cliente_contacto_quitar, que revisan el acceso. */
const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Falta aplicar en Supabase la migración W3b (20270503000100_whatsapp_w3b).'
  : m);

export async function guardarContactoCliente(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cliente = texto(f, 'cliente');
  if (!cliente) return { ok: false, mensaje: 'Falta el cliente.' };
  const nombre = texto(f, 'nombre');
  if (!nombre) return { ok: false, mensaje: 'Anote el nombre del contacto.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  // Corrección 1: 8 dígitos → +591; 9 dígitos que empiezan en 9 → pide +51; sin código no se guarda.
  const tel = normalizarTelefonoContacto(texto(f, 'telefono'));
  if (tel.ok === false) return { ok: false, mensaje: tel.mensaje, campo: 'telefono', errorCampo: tel.mensaje };
  const telefono = tel.ok ? `+${tel.digitos}` : null;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cliente_contacto_guardar', {
    p_cliente: cliente, p_id: texto(f, 'contacto'), p_nombre: nombre, p_cargo: texto(f, 'cargo'),
    p_telefono: telefono, p_correo: texto(f, 'correo'), p_principal: f.get('principal') === 'si',
  });
  if (error) {
    if (error.hint === 'telefono' || error.hint === 'otro_cliente') return { ok: false, mensaje: error.message, campo: 'telefono', errorCampo: error.message };
    return { ok: false, mensaje: amable(error.message) };
  }
  revalidatePath('/catalogos');
  revalidatePath('/comercial/whatsapp');
  return { ok: true, mensaje: 'Contacto guardado. Si ese número ya escribió por WhatsApp, su conversación quedó unida al cliente.' };
}

export async function quitarContactoCliente(f: FormData): Promise<void> {
  const id = texto(f, 'contacto');
  if (!id) return;
  const supabase = await crearClienteServidor();
  await supabase.rpc('cliente_contacto_quitar', { p_id: id });
  revalidatePath('/catalogos');
}

/** Corrección 1 · aviso al escribir el número: si ya tiene conversación de WhatsApp. */
export async function telefonoTieneChat(digitos: string): Promise<boolean> {
  if (!/^\d{10,15}$/.test(digitos)) return false;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('wa_conversaciones').select('id').eq('telefono', digitos).limit(1);
  return (data ?? []).length > 0;
}
