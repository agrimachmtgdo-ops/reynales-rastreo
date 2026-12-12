// Función de Supabase «calcular-ruta» (M1: rutas de referencia).
//
// Pide la ruta entre dos ubicaciones del catálogo (con puntos de paso opcionales)
// y la guarda como BORRADOR con la
// función SQL public.guardar_ruta, usando la sesión de quien la pidió (así se
// aplican los mismos permisos que en el panel: solo administración y logística).
//
// Proveedor:
//  * Google Routes (si existe el secreto GOOGLE_ROUTES_API_KEY): ruta en auto con los
//    mapas de Google. Google no ofrece modo camión en Bolivia ni Chile (solo EE. UU. y
//    Japón), pero sus datos sí siguen las vías troncales que usan los camiones
//    (por ejemplo la Ruta 11 Tambo Quemado → Arica). Pedido «Essentials»: sin tráfico
//    y con hasta 10 puntos de paso (10.000 gratis al mes).
//  * OpenRouteService (secreto ORS_API_KEY), perfil camión, si no hay clave de Google.
//
// Las claves viven solo aquí, como secretos de Supabase; nunca llegan al navegador.
//
// Entrada (JSON): { nombre, origen_id, destino_id, puntos_paso?: string[], alternativas?: boolean }
//                 o { modo: 'renovar' } (trabajo diario; ver migración 20261230000100;
//                 desde la 20270115000100 exige la cabecera x-clave-tarea)
// Salida (JSON):  { rutas: [{ id, nombre, distancia_km, duracion_min }] }  o  { error: "mensaje" }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { manejar } from './manejador.ts';

Deno.serve((req) => manejar(req, { env: (k) => Deno.env.get(k), crearCliente: createClient }));
