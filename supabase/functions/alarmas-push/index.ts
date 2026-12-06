// Función de Supabase «alarmas-push» (Centro de alarmas E3).
//
// Envía los avisos al celular (Web Push) que alarmas_encolar_push() dejó en la cola alarma_push.
// La llama pg_cron cada minuto ('alarmas-push-1-min') solo si hay avisos pendientes, con la cabecera
// x-clave-tarea. Secretos: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY y VAPID_SUBJECT (mailto: o https:).
// La clave pública también se guarda en configuracion 'alarmas_vapid_publica' para el panel.
// Un 404/410 del servicio de avisos = el navegador ya no existe: la suscripción se da de baja sola.
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import webpush from 'npm:web-push@3.6.7';

type Pendiente = { id: number; endpoint: string; p256dh: string; auth: string; nivel: string; titulo: string; detalle: string | null; enlace: string | null; alarma_id: string };

const PREFIJO: Record<string, string> = { urgente: 'Urgente', decidir: 'Por decidir', escalada: 'Escalada' };

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}

/** Algunos generadores entregan la privada en formato largo (PKCS8/PEM): se extraen los 32 bytes de la clave. */
function privada32(b64url: string): string {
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

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Use POST.' }, 405);
  const url = Deno.env.get('SUPABASE_URL');
  const claveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);
  const servicio = createClient(url, claveServicio, { auth: { persistSession: false } });

  const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
  if (valida !== true) return json({ error: 'No autorizado.' }, 401);

  // Acepta la clave como la entregue el generador: sin espacios, comillas ni «=», y en Base64 URL.
  const limpiar = (v: string | undefined) => (v ?? '').replace(/-----[^-]+-----/g, '').replace(/["'\s]/g, '').replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
  const publica = limpiar(Deno.env.get('VAPID_PUBLIC_KEY'));
  const privada = privada32(limpiar(Deno.env.get('VAPID_PRIVATE_KEY')));
  const asunto = Deno.env.get('VAPID_SUBJECT') ?? 'https://reynales-rastreo-despacho.netlify.app';
  if (!publica || !privada) return json({ error: 'Faltan los secretos VAPID_PUBLIC_KEY y VAPID_PRIVATE_KEY.' }, 503);
  try {
    webpush.setVapidDetails(asunto, publica, privada);
  } catch (e) {
    // Sin mostrar las claves: solo el motivo y los largos (pública 87, privada 43 tras extraerla).
    return json({ error: (e as Error).message, largo_publica: publica.length, largo_privada: privada.length }, 503);
  }

  const { data, error } = await servicio.rpc('alarmas_push_pendientes', { p_limite: 50 });
  if (error) return json({ error: error.message }, 500);

  let enviados = 0;
  let fallidos = 0;
  for (const p of (data ?? []) as Pendiente[]) {
    const cuerpo = JSON.stringify({
      titulo: `${PREFIJO[p.nivel] ?? 'Alarma'}: ${p.titulo}`.slice(0, 120),
      cuerpo: (p.detalle ?? 'Toque para ver el detalle en Pendientes.').slice(0, 240),
      enlace: p.enlace && p.enlace.startsWith('/') ? p.enlace : '/pendientes',
      etiqueta: `alarma-${p.alarma_id}`,
      urgente: p.nivel === 'urgente',
    });
    try {
      await webpush.sendNotification({ endpoint: p.endpoint, keys: { p256dh: p.p256dh, auth: p.auth } }, cuerpo, {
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
});
