// Función de Supabase «whatsapp-media» (W1.1 · WhatsApp comercial).
//
// Baja los adjuntos (fotos, audios, documentos, videos, stickers) de los mensajes de WhatsApp y
// los guarda en el almacenamiento privado «whatsapp» como <conversación>/<mensaje>.<ext>.
// Meta conserva cada archivo solo 7 días: por eso se bajan apenas llegan.
//
// La llama el trabajo de pg_cron «wa-adjuntos-5-min» con la cabecera x-clave-tarea (Vault,
// migración 20270115000100_tareas_con_clave.sql); sin esa clave responde 401.
// Necesita el secreto D360_API_KEY (Clave de API del canal en 360dialog). Sin él responde 503
// y no toma ningún adjunto de la cola.
//
// Pasos por adjunto (API de 360dialog):
//   1. GET https://waba-v2.360dialog.io/{media_id} (cabecera D360-API-KEY) → { url, mime_type, file_size }
//   2. GET de esa url cambiando https://lookaside.fbsbx.com por https://waba-v2.360dialog.io
//      (misma cabecera). El enlace dura 5 minutos.
// 360dialog bloquea 30 minutos si hay 20 errores en una hora: la función se detiene al 5.º error
// o ante un 429, y lo que no alcanzó queda para la siguiente vuelta.
//
// Salida (JSON): { descargados, no_disponibles, fallidos, detenido? }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
