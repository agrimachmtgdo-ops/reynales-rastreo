// Función de Supabase «alarmas-push» (Centro de alarmas E3).
//
// Envía los avisos al celular (Web Push) que alarmas_encolar_push() dejó en la cola alarma_push.
// La llama pg_cron cada minuto ('alarmas-push-1-min') solo si hay avisos pendientes, con la cabecera
// x-clave-tarea. Secretos: VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY y VAPID_SUBJECT (mailto: o https:).
// La clave pública también se guarda en configuracion 'alarmas_vapid_publica' para el panel.
// Un 404/410 del servicio de avisos = el navegador ya no existe: la suscripción se da de baja sola.
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import webpush from 'npm:web-push@3.6.7';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient, webpush }));
