'use server';
import { headers } from 'next/headers';
import { createClient } from '@supabase/supabase-js';

/** W5b · el cliente firma desde su celular (sin sesión: la base valida el enlace de un solo uso). */
export async function firmarComoCliente(token: string, pngBase64: string): Promise<{ ok: boolean; mensaje: string }> {
  if (!/^[0-9a-f]{32}$/.test(token)) return { ok: false, mensaje: 'El enlace no es válido.' };
  const limpio = pngBase64.replace(/^data:image\/png;base64,/, '');
  if (limpio.length < 300) return { ok: false, mensaje: 'Firme en el recuadro antes de confirmar.' };
  if (limpio.length > 420000) return { ok: false, mensaje: 'La firma es demasiado grande. Borre y firme de nuevo.' };
  const h = await headers();
  const ip = (h.get('x-nf-client-connection-ip') ?? h.get('x-forwarded-for')?.split(',')[0] ?? '').trim() || null;
  const agente = h.get('user-agent');
  const supabase = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await supabase.rpc('firmar_contrato_cliente', { p_token: token, p_png_base64: limpio, p_ip: ip, p_agente: agente });
  if (error) return { ok: false, mensaje: error.message.includes('no es válida') || error.message.includes('grande') ? error.message : 'No se pudo guardar la firma. Intente de nuevo.' };
  const estado = (data as { estado?: string } | null)?.estado;
  if (estado === 'ok') return { ok: true, mensaje: 'Contrato firmado.' };
  if (estado === 'firmado') return { ok: true, mensaje: 'Este contrato ya estaba firmado.' };
  if (estado === 'vencido') return { ok: false, mensaje: 'El enlace venció. Pida uno nuevo a Industrias Reynales por WhatsApp.' };
  return { ok: false, mensaje: 'Este enlace ya no sirve para firmar. Pida uno nuevo a Industrias Reynales.' };
}
