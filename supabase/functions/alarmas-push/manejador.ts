// Lógica de «alarmas-push» sin dependencias de Deno ni de npm, para poder probarla con Node
// (manejador.test.ts). index.ts solo la conecta con Deno.serve, el cliente de Supabase y web-push.

export type WebPush = {
  setVapidDetails: (asunto: string, publica: string, privada: string) => void;
  // deno-lint-ignore no-explicit-any
  sendNotification: (suscripcion: any, cuerpo: string, opciones?: any) => Promise<unknown>;
};
export type Dependencias = {
  env: (clave: string) => string | undefined;
  // deno-lint-ignore no-explicit-any
  crearCliente: (url: string, clave: string, opciones?: any) => any;
  webpush: WebPush;
};

export type Pendiente = { id: number; endpoint: string; p256dh: string; auth: string; nivel: string; titulo: string; detalle: string | null; enlace: string | null; alarma_id: string };

export const PREFIJO: Record<string, string> = { urgente: 'Urgente', decidir: 'Por decidir', escalada: 'Escalada' };

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}

/** Algunos generadores entregan la privada en formato largo (PKCS8/PEM): se extraen los 32 bytes de la clave. */
export function privada32(b64url: string): string {
  let bytes: Uint8Array;
  try {
    const b64 = b64url.replace(/-/g, '+').replace(/_/g, '/');
    bytes = Uint8Array.from(atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4)), (c) => c.charCodeAt(0));
  } catch {
    return b64url;
  }
  if (bytes.length === 32) return b64url;
  for (let i = 0; i + 34 <= bytes.length; i++) {
    if (bytes[i] === 0x04 && bytes[i + 1] === 0x20) {
      const d = bytes.slice(i + 2, i + 34);
      return btoa(String.fromCharCode(...d)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    }
  }
  return b64url;
}

// Acepta la clave como la entregue el generador: sin espacios, comillas ni «=», y en Base64 URL.
export const limpiar = (v: string | undefined) => (v ?? '').replace(/-----[^-]+-----/g, '').replace(/["'\s]/g, '').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');

/** Contenido del aviso que recibe el navegador (lo muestra el service worker del panel). */
export function aviso(p: Pendiente) {
  return {
    titulo: `${PREFIJO[p.nivel] ?? 'Alarma'}: ${p.titulo}`.slice(0, 120),
    cuerpo: (p.detalle ?? 'Toque para ver el detalle en Pendientes.').slice(0, 240),
    enlace: p.enlace && p.enlace.startsWith('/') ? p.enlace : '/pendientes',
    etiqueta: `alarma-${p.alarma_id}`,
    urgente: p.nivel === 'urgente',
  };
}

export async function manejar(req: Request, deps: Dependencias): Promise<Response> {
  if (req.method !== 'POST') return json({ error: 'Use POST.' }, 405);
  const url = deps.env('SUPABASE_URL');
  const claveServicio = deps.env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);
  const servicio = deps.crearCliente(url, claveServicio, { auth: { persistSession: false } });

  const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
  if (valida !== true) return json({ error: 'No autorizado.' }, 401);

  const publica = limpiar(deps.env('VAPID_PUBLIC_KEY'));
  const privada = privada32(limpiar(deps.env('VAPID_PRIVATE_KEY')));
  const asunto = deps.env('VAPID_SUBJECT') ?? 'https://reynales-rastreo-despacho.netlify.app';
  if (!publica || !privada) return json({ error: 'Faltan los secretos VAPID_PUBLIC_KEY y VAPID_PRIVATE_KEY.' }, 503);
  try {
    deps.webpush.setVapidDetails(asunto, publica, privada);
  } catch (e) {
    // Sin mostrar las claves: solo el motivo y los largos (pública 87, privada 43 tras extraerla).
    return json({ error: (e as Error).message, largo_publica: publica.length, largo_privada: privada.length }, 503);
  }

  const { data, error } = await servicio.rpc('alarmas_push_pendientes', { p_limite: 50 });
  if (error) return json({ error: error.message }, 500);

  let enviados = 0;
  let fallidos = 0;
  for (const p of (data ?? []) as Pendiente[]) {
    const cuerpo = JSON.stringify(aviso(p));
    try {
      await deps.webpush.sendNotification({ endpoint: p.endpoint, keys: { p256dh: p.p256dh, auth: p.auth } }, cuerpo, {
        TTL: p.nivel === 'urgente' ? 6 * 3600 : 3600,
        urgency: p.nivel === 'urgente' ? 'high' : 'normal',
      });
      await servicio.rpc('alarmas_push_resultado', { p_id: p.id, p_ok: true, p_codigo: 201, p_error: null });
      enviados++;
    } catch (e) {
      const codigo = (e as { statusCode?: number }).statusCode ?? null;
      const texto = (e as { body?: string; message?: string }).body || (e as Error).message || 'Error al enviar';
      await servicio.rpc('alarmas_push_resultado', { p_id: p.id, p_ok: false, p_codigo: codigo, p_error: String(texto).slice(0, 250) });
      fallidos++;
    }
  }
  return json({ enviados, fallidos });
}
