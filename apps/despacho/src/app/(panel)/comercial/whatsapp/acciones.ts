'use server';
import { revalidatePath } from 'next/cache';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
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

// ── W2c: responder desde el panel (función «whatsapp-enviar», 360dialog) ─────────────────────

export type Plantilla = { name: string; language: string; category: string; components?: { type: string; text?: string; format?: string }[] };

async function mensajeFuncion(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const respuesta = error.context as Response;
    if (respuesta.status === 404) return 'La función «whatsapp-enviar» todavía no está instalada en Supabase.';
    try {
      const cuerpo = await respuesta.json();
      if (typeof cuerpo?.error === 'string') return cuerpo.error;
    } catch { /* sin cuerpo JSON */ }
    return `La función de envío respondió con un error (${respuesta.status}).`;
  }
  if (error instanceof FunctionsRelayError || error instanceof FunctionsFetchError) {
    return 'No se pudo conectar con la función de envío. Intente de nuevo en unos minutos.';
  }
  return 'No se pudo enviar.';
}

async function invocar(cuerpo: Record<string, unknown>): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ ok?: boolean; aviso?: string; error?: string }>('whatsapp-enviar', { body: cuerpo });
  if (error) return { ok: false, mensaje: await mensajeFuncion(error) };
  if (!data?.ok) return { ok: false, mensaje: data?.error ?? 'No se pudo enviar.' };
  refrescar();
  return { ok: true, mensaje: data.aviso ?? 'Enviado al cliente.' };
}

/** «Enviar al cliente»: respuesta libre (dentro de la ventana de 24 h). */
export async function responder(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const mensaje = texto(datos, 'texto');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!mensaje) return { ok: false, mensaje: 'Escriba la respuesta.', campo: 'texto', errorCampo: 'Dato obligatorio.' };
  if (mensaje.length > 4096) return { ok: false, mensaje: 'WhatsApp admite hasta 4.096 caracteres.', campo: 'texto', errorCampo: 'Demasiado largo.' };
  return invocar({ accion: 'texto', conversacion: conv, texto: mensaje });
}

/** Envía una plantilla aprobada por Meta (obligatoria pasadas 24 h del último mensaje del cliente). */
export async function enviarPlantilla(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const elegida = texto(datos, 'plantilla');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!elegida) return { ok: false, mensaje: 'Elija la plantilla.', campo: 'plantilla', errorCampo: 'Dato obligatorio.' };
  const [nombre, idioma] = elegida.split('|');
  const parametros: string[] = [];
  for (let i = 1; i <= 20; i++) {
    const v = datos.get(`p${i}`);
    if (v == null) break;
    parametros.push(String(v).trim());
  }
  const vacio = parametros.findIndex((x) => !x);
  if (vacio >= 0) return { ok: false, mensaje: 'Complete todos los datos de la plantilla.', campo: `p${vacio + 1}`, errorCampo: 'Dato obligatorio.' };
  return invocar({ accion: 'plantilla', conversacion: conv, nombre, idioma, parametros });
}

/** Lista de plantillas aprobadas (para el selector). */
export async function leerPlantillas(): Promise<{ plantillas: Plantilla[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ plantillas?: Plantilla[] }>('whatsapp-enviar', { body: { accion: 'plantillas' } });
  if (error) return { plantillas: [], error: await mensajeFuncion(error) };
  return { plantillas: data?.plantillas ?? [] };
}

/** «Reintentar» un mensaje que WhatsApp no entregó: se envía de nuevo el mismo texto. */
export async function reintentar(datos: FormData): Promise<void> {
  const id = texto(datos, 'mensaje');
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('wa_mensajes').select('conversacion_id, texto, tipo').eq('id', id).maybeSingle();
  const m = data as { conversacion_id: string; texto: string | null; tipo: string } | null;
  if (!m?.texto || m.tipo !== 'text') return;
  await invocar({ accion: 'texto', conversacion: m.conversacion_id, texto: m.texto });
}

/** Administración: modo de envío (prueba, activo, apagado) y mensaje automático fuera de horario. */
export async function configurarEnvio(datos: FormData): Promise<void> {
  const modo = texto(datos, 'modo');
  const fuera = texto(datos, 'fuera_horario');
  await llamar('wa_configurar_envio', { p_modo: modo, p_fuera_horario: fuera == null ? null : fuera === 'si' });
}
