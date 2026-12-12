// Pruebas de «calcular-ruta»: node --experimental-strip-types supabase/functions/calcular-ruta/manejador.test.ts
// Control de acceso: el panel con sesión de administración o logística; el modo «renovar», solo pg_cron
// con la cabecera x-clave-tarea. Sin permiso no se gasta cupo de Google ni de OpenRouteService.
import { strict as assert } from 'node:assert';
import { CLAVE_TAREA, claveTarea, clienteFalso, conFetch, dependencias, ENV_BASE, fetchProhibido, leer } from '../_pruebas/falsos.ts';
import { clavePublica, claveServicio, manejar, mensajeOrs } from './manejador.ts';

// Claves del proyecto: las antiguas o las nuevas («publishable» y «secret»).
assert.equal(clavePublica((k) => ({ SUPABASE_ANON_KEY: 'anon' } as Record<string, string>)[k]), 'anon');
assert.equal(clavePublica((k) => ({ SUPABASE_PUBLISHABLE_KEYS: '{"default":"sb_publishable_x"}' } as Record<string, string>)[k]), 'sb_publishable_x');
assert.equal(clavePublica(() => 'no es json'), 'no es json'); // la antigua tiene prioridad
assert.equal(clavePublica((k) => (k === 'SUPABASE_PUBLISHABLE_KEYS' ? '{roto' : undefined)), '');
assert.equal(claveServicio((k) => ({ SUPABASE_SECRET_KEYS: '{"otra":"sb_secret_y"}' } as Record<string, string>)[k]), 'sb_secret_y');

// Mensajes de OpenRouteService.
assert.match(mensajeOrs(401, {}), /ORS_API_KEY/);
assert.match(mensajeOrs(429, {}), /cupo/);
assert.match(mensajeOrs(400, { error: { code: 2010 } }), /lejos de una carretera/);
assert.match(mensajeOrs(500, { error: 'x' }), /código 500/);

const ENV = { ...ENV_BASE, GOOGLE_ROUTES_API_KEY: 'clave-google' };
const U1 = '11111111-1111-4111-8111-111111111111';
const U2 = '22222222-2222-4222-8222-222222222222';
const pedir = (cuerpo: unknown, cabeceras: Record<string, string> = {}, metodo = 'POST') =>
  new Request('https://x/calcular-ruta', { method: metodo, headers: cabeceras, body: metodo === 'POST' ? JSON.stringify(cuerpo) : undefined });
const sesion = { Authorization: 'Bearer jwt-de-prueba' };
const google = () => new Response(JSON.stringify({ routes: [{ distanceMeters: 123456, duration: '5400s', polyline: { geoJsonLinestring: { coordinates: [[-63.7, -22], [-63.6, -21.9]] } } }] }), { status: 200 });

await conFetch(fetchProhibido, async () => {
  const deps = () => dependencias(ENV, { servicio: clienteFalso({ clave_tarea_valida: claveTarea }), usuario: clienteFalso({ perfil_actual: { data: 'chofer' } }) });
  // Preflight, método y JSON.
  assert.equal((await manejar(pedir(null, {}, 'OPTIONS'), deps())).status, 200);
  assert.equal((await manejar(pedir(null, {}, 'GET'), deps())).status, 405);
  assert.equal((await manejar(new Request('https://x', { method: 'POST', body: '{roto' }), deps())).status, 400);
  // Sin sesión: 401.
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U2 }), deps())).status, 401);
  // Con sesión de alguien que no es administración ni logística (por ejemplo un chofer anónimo): 403.
  const d = deps();
  const r403 = await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U2 }, sesion), d);
  assert.equal(r403.status, 403);
  // Sesión inválida (PostgREST rechaza el JWT): 401.
  const dMala = dependencias(ENV, { servicio: clienteFalso(), usuario: clienteFalso({ perfil_actual: { error: { message: 'JWT inválido' } } }) });
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U2 }, sesion), dMala)).status, 401);
  // Modo «renovar» sin la clave de la tarea o con otra: 401, sin leer rutas.
  for (const cabeceras of [{}, sesion, { 'x-clave-tarea': 'z'.repeat(64) }]) {
    const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
    const r = await manejar(pedir({ modo: 'renovar' }, cabeceras), dependencias(ENV, { servicio }));
    assert.equal(r.status, 401);
    assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
  }
  // Validación de la entrada (con permiso), antes de pedir nada afuera.
  const admin = () => dependencias(ENV, { servicio: clienteFalso(), usuario: clienteFalso({ perfil_actual: { data: 'logistica' } }) });
  assert.equal((await manejar(pedir({ nombre: '', origen_id: U1, destino_id: U2 }, sesion), admin())).status, 400);
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U1 }, sesion), admin())).status, 400);
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: 'x', destino_id: U2 }, sesion), admin())).status, 400);
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U2, puntos_paso: Array(6).fill(U1) }, sesion), admin())).status, 400);
  // Sin ninguna clave de rutas configurada: 500 con mensaje claro.
  assert.equal((await manejar(pedir({ nombre: 'R', origen_id: U1, destino_id: U2 }, sesion), dependencias(ENV_BASE, { servicio: clienteFalso(), usuario: clienteFalso() }))).status, 500);
});

// Con permiso: pide la ruta a Google y la guarda como borrador con la sesión de quien la pidió.
await conFetch(google, async (pedidos) => {
  const usuario = clienteFalso({ perfil_actual: { data: 'administrador' }, guardar_ruta: { data: 'ruta-1' } }, {
    tablas: { ubicaciones: [{ id: U1, lat: -22, lon: -63.7 }, { id: U2, lat: -21.9, lon: -63.6 }] },
  });
  const deps = dependencias(ENV, { servicio: clienteFalso(), usuario });
  const r = await manejar(pedir({ nombre: 'Yacuiba → Villamontes', origen_id: U1, destino_id: U2 }, sesion), deps);
  assert.equal(r.status, 200);
  assert.deepEqual((await leer(r)).rutas, [{ id: 'ruta-1', nombre: 'Yacuiba → Villamontes', distancia_km: 123.5, duracion_min: 90 }]);
  assert.equal(pedidos.length, 1);
  assert.equal((pedidos[0]!.init!.headers as Record<string, string>)['X-Goog-Api-Key'], 'clave-google');
  assert.equal(deps.creados[0]!.clave, 'clave-publica'); // nunca con la clave de servicio
  assert.deepEqual((deps.creados[0]!.opciones as { global: { headers: unknown } }).global.headers, sesion);
});

// Modo «renovar» con la clave: vuelve a pedir la ruta y la guarda con la clave de servicio.
await conFetch(google, async () => {
  const servicio = clienteFalso({
    clave_tarea_valida: claveTarea,
    rutas_por_renovar: { data: [{ id: 'r1', coordenadas: [[-63.7, -22], [-63.6, -21.9]] }, { id: 'r2', coordenadas: [] }] },
  });
  const r = await manejar(pedir({ modo: 'renovar' }, { 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV, { servicio }));
  assert.deepEqual(await leer(r), { renovadas: 1, fallidas: 1 });
  assert.equal(servicio.llamadas.filter((l) => l.fn === 'renovar_trazado_ruta').length, 1);
});
console.log('ok - calcular-ruta');
