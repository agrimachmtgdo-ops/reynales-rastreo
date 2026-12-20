// Pruebas de «iot-ingesta»: node --experimental-strip-types supabase/functions/iot-ingesta/manejador.test.ts
// Control de acceso: la cabecera x-device-key la valida la base (iot_recibir_lote compara su hash).
import { strict as assert } from 'node:assert';
import { clienteFalso, dependencias, ENV_BASE, leer } from '../_pruebas/falsos.ts';
import { manejar } from './manejador.ts';

const CLAVE = 'a'.repeat(64);
const LOTE = { device: 'EXT-001', schema_version: 1, firmware: '1.1.0', samples: [{ message_id: 'm1', sequence: 1, captured_at: '2026-12-16T03:00:00Z', state: 'RUNNING', run_seconds_total: 3600 }] };
const pedir = (cuerpo: unknown = LOTE, cabeceras: Record<string, string> = { 'x-device-key': CLAVE }, metodo = 'POST') =>
  new Request('https://x/iot-ingesta', { method: metodo, headers: cabeceras, body: metodo === 'GET' ? undefined : typeof cuerpo === 'string' ? cuerpo : JSON.stringify(cuerpo) });

// Solo POST.
assert.equal((await manejar(pedir(LOTE, {}, 'GET'), dependencias(ENV_BASE, { servicio: clienteFalso() }))).status, 405);
// Sin configuración del servidor: 500.
assert.equal((await manejar(pedir(), dependencias({}, { servicio: clienteFalso() }))).status, 500);
// Sin clave o clave corta: 401 sin tocar la base.
for (const cab of [{}, { 'x-device-key': 'corta' }]) {
  const servicio = clienteFalso();
  assert.equal((await manejar(pedir(LOTE, cab), dependencias(ENV_BASE, { servicio }))).status, 401);
  assert.equal(servicio.llamadas.length, 0);
}
// Cuerpo que no es JSON, sin device o demasiado grande: 400/413 sin tocar la base.
{
  const servicio = clienteFalso();
  assert.equal((await manejar(pedir('{roto'), dependencias(ENV_BASE, { servicio }))).status, 400);
  assert.equal((await manejar(pedir({ schema_version: 1, samples: [] }), dependencias(ENV_BASE, { servicio }))).status, 400);
  assert.equal((await manejar(pedir('x'.repeat(70 * 1024)), dependencias(ENV_BASE, { servicio }))).status, 413);
  // 64 KB en caracteres de 2 bytes: se mide en bytes.
  assert.equal((await manejar(pedir('ñ'.repeat(40 * 1024)), dependencias(ENV_BASE, { servicio }))).status, 413);
  assert.equal(servicio.llamadas.length, 0);
}
// Lote válido: pasa código, clave y lote a iot_recibir_lote con la clave de servicio, y devuelve el resumen.
{
  const resumen = { aceptados: ['m1'], repetidos: [], rechazados: [] };
  const servicio = clienteFalso({ iot_recibir_lote: { data: resumen } });
  const deps = dependencias(ENV_BASE, { servicio });
  const r = await manejar(pedir(), deps);
  assert.equal(r.status, 200);
  const cuerpo = (await leer(r)) as Record<string, unknown>;
  const { server_time, ...resto } = cuerpo;
  assert.deepEqual(resto, resumen);
  // La hora del servidor va en la respuesta para que el ESP32 corrija su reloj.
  assert.ok(typeof server_time === 'string' && Math.abs(Date.parse(server_time) - Date.now()) < 5_000);
  assert.deepEqual(servicio.llamadas[0], { fn: 'iot_recibir_lote', args: { p_codigo: 'EXT-001', p_clave: CLAVE, p_lote: LOTE } });
  assert.equal(deps.creados[0]!.clave, ENV_BASE.SUPABASE_SERVICE_ROLE_KEY);
}
// Errores de la base → 401 / 403 / 400; error de conexión → 500.
for (const [codigo, estado] of [['clave', 401], ['inactivo', 403], ['formato', 400], ['frecuencia', 429]] as const) {
  const servicio = clienteFalso({ iot_recibir_lote: { data: { error: codigo, mensaje: 'x' } } });
  assert.equal((await manejar(pedir(), dependencias(ENV_BASE, { servicio }))).status, estado);
}
{
  const servicio = clienteFalso({ iot_recibir_lote: { error: { message: 'caída' } } });
  assert.equal((await manejar(pedir(), dependencias(ENV_BASE, { servicio }))).status, 500);
}
console.log('iot-ingesta: ok');
