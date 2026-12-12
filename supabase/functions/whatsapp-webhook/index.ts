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
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
