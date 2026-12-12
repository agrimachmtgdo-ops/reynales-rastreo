'use server';
import { headers } from 'next/headers';
import { createClient } from '@supabase/supabase-js';
import { empresaPublica } from '@/lib/empresa';

const nombreEmpresa = async () => (await empresaPublica()).nombre_corto;

/** W5b · el cliente firma desde su celular (sin sesión: la base valida el enlace de un solo uso). */
const anonimo = () => createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

/** E3 · Pide el código de 6 dígitos: la función de envío lo manda por WhatsApp al número del enlace. */
export async function pedirCodigoFirma(token: string): Promise<{ ok: boolean; mensaje: string }> {
  if (!/^[0-9a-f]{32}$/.test(token)) return { ok: false, mensaje: 'El enlace no es válido.' };
  const { data, error } = await anonimo().functions.invoke<{ estado?: string; error?: string }>('whatsapp-enviar', {
    body: { accion: 'contrato_codigo', token },
  });
  const estado = data?.estado;
  if (estado === 'enviado') return { ok: true, mensaje: 'Le enviamos el código por WhatsApp. Vence en 10 minutos.' };
  if (estado === 'espere') return { ok: false, mensaje: 'Ya le enviamos un código. Espere un minuto antes de pedir otro.' };
  if (estado === 'limite') return { ok: false, mensaje: `Pidió demasiados códigos con este enlace. Pida un enlace nuevo a ${await nombreEmpresa()}.` };
  if (estado === 'vencido') return { ok: false, mensaje: `El enlace venció. Pida uno nuevo a ${await nombreEmpresa()} por WhatsApp.` };
  if (estado === 'firmado') return { ok: false, mensaje: 'Este contrato ya está firmado.' };
  if (error || estado === 'fallido') return { ok: false, mensaje: `No pudimos enviar el código por WhatsApp. Intente de nuevo en un minuto o avise a ${await nombreEmpresa()}.` };
  return { ok: false, mensaje: `Este enlace ya no sirve para firmar. Pida uno nuevo a ${await nombreEmpresa()}.` };
}

/** E3 · Confirma el código escrito (3 intentos por código; vence a los 10 minutos). */
export async function verificarCodigoFirma(token: string, codigo: string): Promise<{ ok: boolean; mensaje: string }> {
  if (!/^[0-9a-f]{32}$/.test(token)) return { ok: false, mensaje: 'El enlace no es válido.' };
  const limpio = codigo.replace(/\D/g, '');
  if (limpio.length !== 6) return { ok: false, mensaje: 'El código tiene 6 números.' };
  const { data, error } = await anonimo().rpc('contrato_codigo_verificar', { p_token: token, p_codigo: limpio });
  if (error) return { ok: false, mensaje: 'No se pudo revisar el código. Intente de nuevo.' };
  const r = data as { estado?: string; quedan?: number } | null;
  if (r?.estado === 'ok') return { ok: true, mensaje: 'Código correcto.' };
  if (r?.estado === 'incorrecto') return { ok: false, mensaje: `Código incorrecto. ${r.quedan === 1 ? 'Le queda 1 intento' : `Le quedan ${r.quedan} intentos`}.` };
  if (r?.estado === 'bloqueado') return { ok: false, mensaje: 'Se agotaron los 3 intentos de este código. Pida uno nuevo.' };
  if (r?.estado === 'vencido') return { ok: false, mensaje: 'El código venció. Pida uno nuevo.' };
  if (r?.estado === 'sin_codigo') return { ok: false, mensaje: 'Primero pida el código.' };
  return { ok: false, mensaje: `Este enlace ya no sirve para firmar. Pida uno nuevo a ${await nombreEmpresa()}.` };
}

export async function firmarComoCliente(token: string, pngBase64: string, identidad: { nombre: string; documento: string; declara: boolean }): Promise<{ ok: boolean; mensaje: string }> {
  if (!/^[0-9a-f]{32}$/.test(token)) return { ok: false, mensaje: 'El enlace no es válido.' };
  if (!/\S+\s+\S+/.test(identidad.nombre.trim())) return { ok: false, mensaje: 'Escriba su nombre completo (nombre y apellido).' };
  if (identidad.documento.trim().length < 4) return { ok: false, mensaje: 'Escriba su número de documento.' };
  if (!identidad.declara) return { ok: false, mensaje: 'Marque la declaración de facultad para firmar por la empresa.' };
  const limpio = pngBase64.replace(/^data:image\/png;base64,/, '');
  if (limpio.length < 300) return { ok: false, mensaje: 'Firme en el recuadro antes de confirmar.' };
  if (limpio.length > 420000) return { ok: false, mensaje: 'La firma es demasiado grande. Borre y firme de nuevo.' };
  const h = await headers();
  const ip = (h.get('x-nf-client-connection-ip') ?? h.get('x-forwarded-for')?.split(',')[0] ?? '').trim() || null;
  const agente = h.get('user-agent');
  const { data, error } = await anonimo().rpc('firmar_contrato_cliente', {
    p_token: token, p_png_base64: limpio, p_ip: ip, p_agente: agente,
    p_nombre: identidad.nombre, p_documento: identidad.documento, p_declara: identidad.declara,
  });
  // Los mensajes de la base sobre la firma, el nombre, el documento y la declaración se muestran tal cual.
  if (error) return { ok: false, mensaje: /no es válida|grande|nombre completo|documento|declaración/.test(error.message) ? error.message : 'No se pudo guardar la firma. Intente de nuevo.' };
  const estado = (data as { estado?: string } | null)?.estado;
  if (estado === 'ok') return { ok: true, mensaje: 'Contrato firmado.' };
  if (estado === 'firmado') return { ok: true, mensaje: 'Este contrato ya estaba firmado.' };
  if (estado === 'vencido') return { ok: false, mensaje: `El enlace venció. Pida uno nuevo a ${await nombreEmpresa()} por WhatsApp.` };
  if (estado === 'falta_codigo') return { ok: false, mensaje: 'Confirme el código que le enviamos por WhatsApp (vale 30 minutos después de confirmarlo).' };
  return { ok: false, mensaje: `Este enlace ya no sirve para firmar. Pida uno nuevo a ${await nombreEmpresa()}.` };
}
