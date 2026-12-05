'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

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
  const telefono = texto(f, 'telefono');
  if (telefono && telefono.replace(/\D/g, '').length < 8) return { ok: false, mensaje: 'Teléfono no válido: escríbalo con código de país, por ejemplo +591 71234567.', campo: 'telefono', errorCampo: 'Teléfono no válido.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cliente_contacto_guardar', {
    p_cliente: cliente, p_id: texto(f, 'contacto'), p_nombre: nombre, p_cargo: texto(f, 'cargo'),
    p_telefono: telefono, p_correo: texto(f, 'correo'), p_principal: f.get('principal') === 'si',
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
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
