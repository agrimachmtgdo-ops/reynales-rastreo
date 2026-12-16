// Función de Supabase «iot-ingesta» (INDREY IoT · E1).
//
// Recibe los lotes del ESP32 de cada extrusora (hasta 50 muestras, schema_version 1) y los pasa a
// iot_recibir_lote (migración 20280312000100), que valida la clave, los tipos y los rangos y guarda sin repetir.
// No usa sesión: exige la cabecera x-device-key con la clave del dispositivo (se ve una sola vez al darlo de alta
// en Producción → Centro de control → Dispositivos). La clave de servicio queda solo aquí, en el servidor.
//
// Entrada: POST JSON { device: "EXT-001", schema_version: 1, firmware?: "1.1.0", samples: [...] }
// Salida (JSON): { aceptados: [message_id], repetidos: [message_id], rechazados: [{ message_id, motivo }] }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
