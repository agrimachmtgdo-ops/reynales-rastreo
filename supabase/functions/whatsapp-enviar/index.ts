// Función de Supabase «whatsapp-enviar» (W2c · WhatsApp comercial).
//
// Envía desde el panel por la API de 360dialog (coexistencia: lo enviado aparece también en la app
// WhatsApp Business del celular de la oficina). Acciones (POST JSON { accion, ... }):
//   «texto»        { conversacion, texto }                       respuesta libre (ventana de 24 h abierta)
//   «plantilla»    { conversacion, nombre, idioma, parametros[] } plantilla aprobada por Meta (siempre se puede)
//   «plantillas»   { todas? }                                    plantillas aprobadas (o todas, con su estado)
//   «fuera_horario» {}                                           mensaje automático (pg_cron, cabecera x-clave-tarea)
//   «proforma»     { cotizacion, contacto }                      W4b: PDF de la proforma con botones «Acepto» / «Consulta»
//   «proforma_respuestas» {}                                     W4b: respuestas automáticas a los botones (pg_cron)
//   «contrato»     { contrato, contacto }                        W5b: enlace de firma de un solo uso (con el PDF del contrato)
//   «contrato_copias» {}                                         W5b: copia final firmada al cliente (pg_cron)
//   «contrato_codigo» { token }                                  E3: código de 6 dígitos para firmar (página pública /f/, sin sesión)
//
// Las tres primeras exigen la sesión del panel (cabecera Authorization): la función revisa que la
// persona pueda ver la conversación (wa_exigir) y enviar (wa_puede_enviar: modo prueba = solo
// administración). Necesita el secreto D360_API_KEY.
// Lo enviado se guarda con wa_registrar_envio; el estado (entregado, leído, fallido) llega después
// por el webhook. 360dialog bloquea 30 minutos con 20 errores en una hora: el cron se detiene al 3.er error.
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
