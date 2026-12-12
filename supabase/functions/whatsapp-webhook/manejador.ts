// Lógica de «whatsapp-webhook» sin dependencias de Deno ni de npm, para poder probarla con Node
// (manejador.test.ts). index.ts solo la conecta con Deno.serve y el cliente de Supabase.

export type Entorno = (clave: string) => string | undefined;
// deno-lint-ignore no-explicit-any
export type Dependencias = { env: Entorno; crearCliente: (url: string, clave: string, opciones?: any) => any };

export async function manejar(req: Request, deps: Dependencias): Promise<Response> {
  if (req.method === 'GET') return verificarMeta(req, deps.env);
  if (req.method !== 'POST') return json({ error: 'Método no permitido.' }, 405);

  const url = deps.env('SUPABASE_URL');
  const claveServicio = deps.env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);

  const cuerpo = await req.text();
  if (cuerpo.length > 2_000_000) return json({ error: 'Aviso demasiado grande.' }, 413);
  if (!(await autorizado(req, cuerpo, deps.env))) return json({ error: 'No autorizado.' }, 401);

  let datos: unknown;
  try {
    datos = JSON.parse(cuerpo);
  } catch {
    return json({ error: 'JSON inválido.' }, 400);
  }
  if (!datos || typeof datos !== 'object' || Array.isArray(datos)) return json({ error: 'Formato inesperado.' }, 400);

  const supabase = deps.crearCliente(url, claveServicio, { auth: { persistSession: false } });
  const { data, error } = await supabase.rpc('wa_registrar_evento', { p_cuerpo: datos });
  if (error) {
    await supabase.rpc('wa_evento_fallido', { p_cuerpo: datos, p_error: error.message });
    return json({ error: 'No se pudo guardar.' }, 500);
  }
  return json({ ok: true, mensajes: data ?? 0 });
}

export async function autorizado(req: Request, cuerpo: string, env: Entorno): Promise<boolean> {
  const clave = env('WHATSAPP_WEBHOOK_CLAVE') ?? '';
  const secreto = env('WHATSAPP_APP_SECRET') ?? '';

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

export function verificarMeta(req: Request, env: Entorno): Response {
  const token = env('WHATSAPP_VERIFY_TOKEN') ?? '';
  const p = new URL(req.url).searchParams;
  if (token && p.get('hub.mode') === 'subscribe' && iguales(p.get('hub.verify_token') ?? '', token)) {
    return new Response(p.get('hub.challenge') ?? '', { status: 200, headers: { 'Content-Type': 'text/plain' } });
  }
  return new Response('No autorizado.', { status: 403 });
}

// Comparación en tiempo constante (no revela cuántos caracteres coinciden).
export function iguales(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
