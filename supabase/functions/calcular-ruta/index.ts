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

// api.openrouteservice.org fue reemplazada por api.heigit.org (anuncio de HeiGIT, abril 2026).
const ORS_BASE = 'https://api.heigit.org/openrouteservice/v2/directions';
const ORS_URL = `${ORS_BASE}/driving-hgv/geojson`;
const ORS_URL_GENERAL = `${ORS_BASE}/driving-car/geojson`;
// Si el camino general es al menos 15 % más corto que el de camión, se guarda también
// como borrador «(vía general)» para que logística compare: en algunos tramos andinos
// (por ejemplo Tambo Quemado → Arica) los datos del mapa cierran vías que los camiones sí usan.
const UMBRAL_VIA_GENERAL = 0.85;
const GOOGLE_URL = 'https://routes.googleapis.com/directions/v2:computeRoutes';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_PUNTOS_PASO = 5;

// Perfil camión pesado SIN límites de peso ni tamaño: los límites cargados en
// OpenStreetMap para la región son incompletos y alargaban rutas sin motivo.
// El perfil sigue respetando las vías marcadas como prohibidas para camiones.

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function responder(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { ...CORS, 'Content-Type': 'application/json' } });
}
const fallo = (mensaje: string, estado: number) => responder({ error: mensaje }, estado);

/** Clave pública del proyecto: la antigua (anon) o, en proyectos nuevos, la primera «publishable». */
function clavePublica(): string {
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  if (anon) return anon;
  try {
    const claves = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') ?? '{}') as Record<string, string>;
    return claves.default ?? Object.values(claves)[0] ?? '';
  } catch {
    return '';
  }
}

interface Entrada {
  nombre?: unknown;
  origen_id?: unknown;
  destino_id?: unknown;
  puntos_paso?: unknown;
  alternativas?: unknown;
  modo?: unknown;
}

/** Traduce los errores de OpenRouteService a un mensaje claro. */
function mensajeOrs(estado: number, cuerpo: { error?: { code?: number; message?: string } | string }): string {
  const codigo = typeof cuerpo.error === 'object' ? cuerpo.error?.code : undefined;
  if (estado === 401 || estado === 403) return 'OpenRouteService rechazó la clave. Revise el secreto ORS_API_KEY en Supabase.';
  if (estado === 429) return 'Se agotó el cupo gratuito de OpenRouteService por hoy. Intente de nuevo mañana.';
  if (codigo === 2010) return 'Algún punto está lejos de una carretera. Revise las coordenadas de la ubicación en Catálogos.';
  if (codigo === 2009) return 'OpenRouteService no encontró una ruta para camión entre esos puntos.';
  if (codigo === 2004) return 'La ruta es demasiado larga para el servicio. Agregue un punto de paso intermedio.';
  return `OpenRouteService no pudo calcular la ruta (código ${codigo ?? estado}).`;
}

/** Clave de servicio (solo para el modo «renovar»): la antigua o la primera «secret». */
function claveServicio(): string {
  const antigua = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (antigua) return antigua;
  try {
    const claves = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}') as Record<string, string>;
    return claves.default ?? Object.values(claves)[0] ?? '';
  } catch {
    return '';
  }
}

type Tramo = { geometry?: { coordinates?: [number, number][] }; properties?: { summary?: { distance?: number; duration?: number } } };

/**
 * Pide la ruta a Google Routes (modo auto, «Essentials»: sin tráfico, hasta 10 puntos de paso).
 * Devuelve los caminos (el primero es el principal) o un mensaje de error.
 */
async function rutaGoogle(clave: string, coordenadas: [number, number][], alternativas: boolean): Promise<{ tramos: Tramo[] } | { error: string }> {
  const punto = ([lon, lat]: [number, number]) => ({ location: { latLng: { latitude: lat, longitude: lon } } });
  let r: Response;
  let cg: { routes?: { distanceMeters?: number; duration?: string; polyline?: { geoJsonLinestring?: { coordinates?: [number, number][] } } }[]; error?: { status?: string; message?: string } };
  try {
    r = await fetch(GOOGLE_URL, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Goog-Api-Key': clave,
        'X-Goog-FieldMask': 'routes.distanceMeters,routes.duration,routes.polyline.geoJsonLinestring',
      },
      body: JSON.stringify({
        origin: punto(coordenadas[0]!),
        destination: punto(coordenadas[coordenadas.length - 1]!),
        intermediates: coordenadas.slice(1, -1).map(punto),
        travelMode: 'DRIVE',
        routingPreference: 'TRAFFIC_UNAWARE',
        computeAlternativeRoutes: alternativas,
        polylineEncoding: 'GEO_JSON_LINESTRING',
        languageCode: 'es',
        units: 'METRIC',
      }),
      signal: AbortSignal.timeout(25_000),
    });
    cg = await r.json().catch(() => ({}));
  } catch {
    return { error: 'No se pudo conectar con Google. Intente de nuevo en unos minutos.' };
  }
  if (!r.ok) {
    console.error('Google Routes', r.status, cg.error?.status, cg.error?.message);
    if (r.status === 403 || r.status === 401) return { error: 'Google rechazó la clave. Revise que la API «Routes API» esté habilitada y el secreto GOOGLE_ROUTES_API_KEY en Supabase.' };
    if (r.status === 429) return { error: 'Se superó el límite de consultas a Google. Intente más tarde.' };
    return { error: `Google no pudo calcular la ruta (${cg.error?.status ?? r.status}).` };
  }
  const tramos = (cg.routes ?? [])
    .filter((ruta) => (ruta.polyline?.geoJsonLinestring?.coordinates?.length ?? 0) >= 2)
    .map((ruta) => ({
      geometry: { coordinates: ruta.polyline!.geoJsonLinestring!.coordinates! },
      properties: { summary: { distance: ruta.distanceMeters ?? 0, duration: parseFloat(ruta.duration ?? '0') || 0 } },
    }));
  if (tramos.length === 0) return { error: 'Google no encontró una ruta entre esos puntos. Revise las coordenadas en Catálogos.' };
  return { tramos };
}

/**
 * Modo «renovar» (lo llama el trabajo diario de pg_cron, sin sesión): vuelve a pedir a
 * Google las rutas aprobadas con más de 25 días, con los mismos puntos. Las condiciones
 * de Google permiten guardar las coordenadas como máximo 30 días. Es seguro dejarlo
 * abierto: solo renueva lo que ya venció, así que repetir la llamada no gasta cupo.
 */
async function renovar(claveGoogle: string, claveTarea: string): Promise<Response> {
  const servicio = createClient(Deno.env.get('SUPABASE_URL')!, claveServicio(), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  // Solo el trabajo diario de pg_cron (con la clave de Vault) puede pedir renovaciones a Google.
  const { data: valida } = await servicio.rpc('clave_tarea_valida', { p_clave: claveTarea });
  if (valida !== true) return fallo('No autorizado.', 401);
  if (!claveGoogle) return responder({ renovadas: 0, motivo: 'sin clave de Google' });
  const { data, error } = await servicio.rpc('rutas_por_renovar', { p_dias: 25, p_limite: 20 });
  if (error) return fallo(`No se pudieron leer las rutas por renovar: ${error.message}`, 500);
  let renovadas = 0;
  const fallidas: string[] = [];
  for (const fila of (data ?? []) as { id: string; coordenadas: [number, number][] | null }[]) {
    const coords = fila.coordenadas ?? [];
    if (coords.length < 2) { fallidas.push(fila.id); continue; }
    const resultado = await rutaGoogle(claveGoogle, coords, false);
    const tramo = 'tramos' in resultado ? resultado.tramos[0] : undefined;
    if (!tramo) { fallidas.push(fila.id); continue; }
    const { error: errorGuardar } = await servicio.rpc('renovar_trazado_ruta', {
      p_id: fila.id,
      p_coordenadas: tramo.geometry!.coordinates,
      p_distancia_m: tramo.properties?.summary?.distance ?? 0,
      p_duracion_s: tramo.properties?.summary?.duration ?? 0,
    });
    if (errorGuardar) fallidas.push(fila.id); else renovadas++;
  }
  if (fallidas.length) console.error('Rutas sin renovar', fallidas);
  return responder({ renovadas, fallidas: fallidas.length });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return fallo('Método no permitido.', 405);

  const claveGoogle = Deno.env.get('GOOGLE_ROUTES_API_KEY') ?? '';
  const claveOrs = Deno.env.get('ORS_API_KEY') ?? '';

  let entrada: Entrada;
  try {
    entrada = await req.json();
  } catch {
    return fallo('La solicitud no es válida.', 400);
  }
  if (entrada.modo === 'renovar') return renovar(claveGoogle, req.headers.get('x-clave-tarea') ?? '');

  const autorizacion = req.headers.get('Authorization');
  if (!autorizacion) return fallo('Inicie sesión en el panel.', 401);
  if (!claveGoogle && !claveOrs) return fallo('Falta configurar la clave de rutas (secreto GOOGLE_ROUTES_API_KEY en Supabase).', 500);
  const nombre = typeof entrada.nombre === 'string' ? entrada.nombre.trim().slice(0, 100) : '';
  const origen = typeof entrada.origen_id === 'string' ? entrada.origen_id : '';
  const destino = typeof entrada.destino_id === 'string' ? entrada.destino_id : '';
  const pasos = Array.isArray(entrada.puntos_paso) ? entrada.puntos_paso.filter((p): p is string => typeof p === 'string' && p !== '') : [];
  if (!nombre) return fallo('Escriba un nombre para la ruta.', 400);
  if (!UUID.test(origen) || !UUID.test(destino) || pasos.some((p) => !UUID.test(p))) return fallo('Elija origen, destino y puntos de paso de la lista.', 400);
  if (origen === destino) return fallo('Elija un origen y un destino distintos.', 400);
  if (pasos.length > MAX_PUNTOS_PASO) return fallo(`Use como máximo ${MAX_PUNTOS_PASO} puntos de paso.`, 400);
  // Las alternativas solo existen para un trayecto sin puntos de paso (regla de OpenRouteService).
  const alternativas = entrada.alternativas === true && pasos.length === 0;

  const supabase = createClient(Deno.env.get('SUPABASE_URL')!, clavePublica(), {
    global: { headers: { Authorization: autorizacion } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Permiso antes de gastar cupo de OpenRouteService (guardar_ruta lo vuelve a revisar).
  const { data: perfil, error: errorPerfil } = await supabase.rpc('perfil_actual');
  if (errorPerfil) return fallo('No se pudo verificar su sesión. Vuelva a iniciar sesión.', 401);
  if (perfil !== 'administrador' && perfil !== 'logistica') return fallo('Solo administración y logística pueden calcular rutas.', 403);

  // Coordenadas de los puntos, en el orden origen → pasos → destino.
  const ids = [origen, ...pasos, destino];
  const { data: ubicaciones, error: errorUbic } = await supabase.from('ubicaciones').select('id, lat, lon').in('id', ids);
  if (errorUbic) return fallo('No se pudieron leer las ubicaciones.', 500);
  const porId = new Map((ubicaciones ?? []).map((u: { id: string; lat: number; lon: number }) => [u.id, u]));
  const coordenadas: [number, number][] = [];
  for (const id of ids) {
    const u = porId.get(id);
    if (!u) return fallo('Una de las ubicaciones elegidas no existe.', 400);
    coordenadas.push([u.lon, u.lat]);
  }

  const validos = (c: { features?: unknown[] }) => ((c.features ?? []) as Tramo[]).filter((f) => (f.geometry?.coordinates?.length ?? 0) >= 2);

  /** Guarda cada camino como borrador y responde con la lista. */
  const guardarTodo = async (caminos: { f: Tramo; nombre: string; perfil: string }[], extra: Record<string, unknown>) => {
    const rutas: { id: string; nombre: string; distancia_km: number; duracion_min: number }[] = [];
    for (const { f, nombre: nombreRuta, perfil: perfilRuta } of caminos) {
      const distancia = f.properties?.summary?.distance ?? 0;
      const duracion = f.properties?.summary?.duration ?? 0;
      const { data: id, error } = await supabase.rpc('guardar_ruta', {
        p_nombre: nombreRuta,
        p_origen: origen,
        p_destino: destino,
        p_puntos_paso: pasos,
        p_coordenadas: f.geometry!.coordinates,
        p_distancia_m: distancia,
        p_duracion_s: duracion,
        p_perfil: perfilRuta,
      });
      if (error) return fallo(`No se pudo guardar la ruta: ${error.message}`, error.code === '42501' ? 403 : 500);
      rutas.push({ id: id as string, nombre: nombreRuta, distancia_km: Math.round(distancia / 100) / 10, duracion_min: Math.round(duracion / 60) });
    }
    return responder({ rutas, sin_alternativas: false, via_general: false, ...extra });
  };

  if (claveGoogle) {
    const resultado = await rutaGoogle(claveGoogle, coordenadas, alternativas);
    if ('error' in resultado) return fallo(resultado.error, 502);
    return guardarTodo(resultado.tramos.map((f, i) => ({
      f, nombre: i === 0 ? nombre : `${nombre} (alternativa ${i})`, perfil: 'google-drive',
    })), {});
  }

  const pedido: Record<string, unknown> = {
    coordinates: coordenadas,
    // -1 = sin límite para acercar el punto a la carretera (la fábrica puede estar a cierta distancia).
    radiuses: coordenadas.map(() => -1),
    preference: 'recommended',
    instructions: false,
    units: 'm',
    options: { vehicle_type: 'hgv' },
  };
  if (alternativas) pedido.alternative_routes = { target_count: 3, share_factor: 0.6, weight_factor: 1.4 };

  const pedirRuta = async (cuerpoPedido: Record<string, unknown>, url = ORS_URL) => {
    const r = await fetch(url, {
      method: 'POST',
      headers: { Authorization: claveOrs, 'Content-Type': 'application/json', Accept: 'application/geo+json, application/json' },
      body: JSON.stringify(cuerpoPedido),
      signal: AbortSignal.timeout(25_000),
    });
    return { r, cuerpo: await r.json().catch(() => ({})) };
  };

  let respuesta: Response;
  let cuerpo: { features?: unknown[]; error?: { code?: number; message?: string } | string };
  let sinAlternativas = false;
  try {
    ({ r: respuesta, cuerpo } = await pedirRuta(pedido));
    // El plan gratuito solo da alternativas en trayectos de hasta 100 km (código 2004):
    // en ese caso se pide solo la ruta principal.
    const codigo = typeof cuerpo.error === 'object' ? cuerpo.error?.code : undefined;
    if (!respuesta.ok && alternativas && codigo === 2004) {
      delete pedido.alternative_routes;
      sinAlternativas = true;
      ({ r: respuesta, cuerpo } = await pedirRuta(pedido));
    }
  } catch {
    return fallo('No se pudo conectar con OpenRouteService. Intente de nuevo en unos minutos.', 502);
  }
  if (!respuesta.ok) return fallo(mensajeOrs(respuesta.status, cuerpo), 502);

  const caminos: { f: Tramo; nombre: string; perfil: string }[] = validos(cuerpo).map((f, i) => ({
    f, nombre: i === 0 ? nombre : `${nombre} (alternativa ${i})`, perfil: 'driving-hgv',
  }));
  if (caminos.length === 0) return fallo('OpenRouteService no devolvió ninguna ruta.', 502);

  // Comparación con el camino general (sin reglas de camión). Si falla, se sigue solo con la de camión.
  let viaGeneral = false;
  try {
    const general = { ...pedido };
    delete general.options;
    delete general.alternative_routes;
    const { r, cuerpo: cuerpoGeneral } = await pedirRuta(general, ORS_URL_GENERAL);
    const g = r.ok ? validos(cuerpoGeneral)[0] : undefined;
    const kmCamion = caminos[0]!.f.properties?.summary?.distance ?? 0;
    const kmGeneral = g?.properties?.summary?.distance ?? 0;
    if (g && kmGeneral > 0 && kmCamion > 0 && kmGeneral <= kmCamion * UMBRAL_VIA_GENERAL) {
      caminos.push({ f: g, nombre: `${nombre} (vía general)`, perfil: 'driving-car' });
      viaGeneral = true;
    }
  } catch { /* sin comparación */ }

  return guardarTodo(caminos, { sin_alternativas: sinAlternativas, via_general: viaGeneral });
});
