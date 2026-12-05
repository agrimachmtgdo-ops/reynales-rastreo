// Función de Supabase «whatsapp-webhook» (W1 · atención comercial por WhatsApp).
//
// Recibe los avisos del proveedor de la API oficial de WhatsApp (360dialog, con el número
// comercial en modo coexistencia) y los guarda con wa_registrar_evento (migración
// 20270217000100_whatsapp_conexion.sql): mensajes del cliente, respuestas enviadas desde el
// celular, estados y el historial importado. Con eso se mide la primera respuesta.
//
// No usa sesión de usuario (verify_jwt = false en config.toml). Solo acepta avisos que traen:
//   · la cabecera x-clave-webhook igual al secreto WHATSAPP_WEBHOOK_CLAVE (360dialog permite
//     fijar cabeceras propias al registrar el webhook), o
//   · la firma x-hub-signature-256 de Meta, si se conecta directo a Meta (WHATSAPP_APP_SECRET).
// Sin ninguno de los dos secretos configurados, rechaza todo.
//
// GET con hub.challenge: verificación de Meta (WHATSAPP_VERIFY_TOKEN), solo si se conecta directo.
//
// Respuestas: 200 { ok, mensajes } · 401 sin autorización · 400 JSON inválido ·
// 500 si la base falló (el proveedor reintenta; los mensajes no se duplican).
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';

Deno.serve(async (req) => {
  if (req.method === 'GET') return verificarMeta(req);
  if (req.method !== 'POST') return json({ error: 'Método no permitido.' }, 405);

  const url = Deno.env.get('SUPABASE_URL');
  const claveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);

  const cuerpo = await req.text();
  if (cuerpo.length > 2_000_000) return json({ error: 'Aviso demasiado grande.' }, 413);
  if (!(await autorizado(req, cuerpo))) return json({ error: 'No autorizado.' }, 401);

  let datos: unknown;
  try {
    datos = JSON.parse(cuerpo);
  } catch {
    return json({ error: 'JSON inválido.' }, 400);
  }
  if (!datos || typeof datos !== 'object' || Array.isArray(datos)) return json({ error: 'Formato inesperado.' }, 400);

  const supabase = createClient(url, claveServicio, { auth: { persistSession: false } });
  const { data, error } = await supabase.rpc('wa_registrar_evento', { p_cuerpo: datos });
  if (error) {
    await supabase.rpc('wa_evento_fallido', { p_cuerpo: datos, p_error: error.message });
    return json({ error: 'No se pudo guardar.' }, 500);
  }
  return json({ ok: true, mensajes: data ?? 0 });
});

async function autorizado(req: Request, cuerpo: string): Promise<boolean> {
  const clave = Deno.env.get('WHATSAPP_WEBHOOK_CLAVE') ?? '';
  const secreto = Deno.env.get('WHATSAPP_APP_SECRET') ?? '';

  if (clave.length >= 24) {
    const recibida = req.headers.get('x-clave-webhook') ?? '';
    if (recibida && iguales(recibida, clave)) return true;
  }
  if (secreto) {
    const firma = req.headers.get('x-hub-signature-256') ?? '';
    if (firma.startsWith('sha256=')) {
      const llave = await crypto.subtle.importKey('raw', new TextEncoder().encode(secreto), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
      const mac = new Uint8Array(await crypto.subtle.sign('HMAC', llave, new TextEncoder().encode(cuerpo)));
      const esperada = 'sha256=' + [...mac].map((b) => b.toString(16).padStart(2, '0')).join('');
      if (iguales(firma.toLowerCase(), esperada)) return true;
    }
  }
  return false;
}

function verificarMeta(req: Request): Response {
  const token = Deno.env.get('WHATSAPP_VERIFY_TOKEN') ?? '';
  const p = new URL(req.url).searchParams;
  if (token && p.get('hub.mode') === 'subscribe' && iguales(p.get('hub.verify_token') ?? '', token)) {
    return new Response(p.get('hub.challenge') ?? '', { status: 200, headers: { 'Content-Type': 'text/plain' } });
  }
  return new Response('No autorizado.', { status: 403 });
}

// Comparación en tiempo constante (no revela cuántos caracteres coinciden).
function iguales(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
