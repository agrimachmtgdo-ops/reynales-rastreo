'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Bandeja de WhatsApp (W2b): acciones del equipo. Todas pasan por funciones de la base que revisan el acceso. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Falta aplicar en Supabase la migración de la bandeja de WhatsApp (W2a).'
  : m);
const refrescar = () => revalidatePath('/comercial/whatsapp');

async function llamar(fn: string, args: Record<string, unknown>): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(fn, args);
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Listo.' };
}

/** «Tomar conversación»: pasa a ser de quien la toma. */
export async function tomar(datos: FormData): Promise<void> {
  const conv = texto(datos, 'conversacion');
  if (conv) await llamar('wa_tomar', { p_conversacion: conv });
}

/** «Pasar a» otra persona de comercial, gerencia o administración. */
export async function pasar(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const usuario = texto(datos, 'usuario');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!usuario) return { ok: false, mensaje: 'Elija a quién pasarla.', campo: 'usuario', errorCampo: 'Dato obligatorio.' };
  const r = await llamar('wa_pasar', { p_conversacion: conv, p_usuario: usuario });
  return r.ok ? { ok: true, mensaje: 'Conversación pasada.' } : r;
}

/** Tipo de contacto: solo cliente y prospecto cuentan para la meta. */
export async function ponerTipo(datos: FormData): Promise<void> {
  const conv = texto(datos, 'conversacion');
  const tipo = texto(datos, 'tipo');
  if (conv) await llamar('wa_poner_tipo', { p_conversacion: conv, p_tipo: tipo === 'ninguno' ? null : tipo });
}

/** Une la conversación a un cliente del catálogo (o la separa). */
export async function unirCliente(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const cliente = texto(datos, 'cliente');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const r = await llamar('wa_unir_cliente', { p_conversacion: conv, p_cliente: cliente === 'ninguno' ? null : cliente });
  return r.ok ? { ok: true, mensaje: cliente && cliente !== 'ninguno' ? 'Unida al cliente.' : 'Separada del cliente.' } : r;
}

/** Nota interna: el cliente nunca la ve. */
export async function agregarNota(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const nota = texto(datos, 'nota');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!nota) return { ok: false, mensaje: 'Escriba la nota.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  if (nota.length > 2000) return { ok: false, mensaje: 'La nota admite hasta 2.000 caracteres.', campo: 'nota', errorCampo: 'Demasiado larga.' };
  const r = await llamar('wa_agregar_nota', { p_conversacion: conv, p_texto: nota });
  return r.ok ? { ok: true, mensaje: 'Nota guardada (el cliente no la ve).' } : r;
}

/** Al abrir una conversación con mensajes sin leer. */
export async function marcarLeida(conversacion: string): Promise<void> {
  const supabase = await crearClienteServidor();
  await supabase.rpc('wa_marcar_leida', { p_conversacion: conversacion });
}

/** Botón «Ausente»: mientras está activo, lo nuevo y los avisos van al respaldo. */
export async function cambiarAusente(datos: FormData): Promise<void> {
  await llamar('wa_marcar_ausente', { p_ausente: texto(datos, 'ausente') === 'si' });
}

/** El aviso ya se mostró (no vuelve a sonar). */
export async function alertaVista(id: number): Promise<void> {
  const supabase = await crearClienteServidor();
  await supabase.rpc('wa_alerta_vista', { p_alerta: id });
}
