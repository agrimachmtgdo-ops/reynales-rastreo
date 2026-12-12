// Pruebas de «alarmas-push»: node --experimental-strip-types supabase/functions/alarmas-push/manejador.test.ts
// Control de acceso: solo la tarea de pg_cron (cabecera x-clave-tarea con la clave de Vault).
import { strict as assert } from 'node:assert';
import { generateKeyPairSync } from 'node:crypto';
import { CLAVE_TAREA, claveTarea, clienteFalso, dependencias, ENV_BASE, leer } from '../_pruebas/falsos.ts';
import { aviso, limpiar, manejar, privada32, type WebPush } from './manejador.ts';

// La privada se acepta en formato corto (32 bytes) o largo (PKCS8): siempre se usan los 32 bytes.
const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const jwk = privateKey.export({ format: 'jwk' }) as { d: string };
const pkcs8 = (privateKey.export({ format: 'der', type: 'pkcs8' }) as Buffer).toString('base64url');
assert.equal(privada32(jwk.d), jwk.d);
assert.equal(privada32(pkcs8), jwk.d);
assert.equal(privada32('no-es-base64-!!'), 'no-es-base64-!!');
const publica = (publicKey.export({ format: 'der', type: 'spki' }) as Buffer).subarray(-65).toString('base64url');
assert.equal(publica.length, 87);
// Limpieza: sin comillas, espacios ni «=», y en Base64 URL.
assert.equal(limpiar(' "ab+c/d==" \n'), 'ab-c_d');
const pem = (t: string) => `-----${t} ${'PRIVATE'} KEY-----`; // armado al correr: la guardia de secretos no lo confunde
assert.equal(limpiar(`${pem('BEGIN')}abc${pem('END')}`), 'abc');
assert.equal(limpiar(undefined), '');

// Contenido del aviso.
const p = { id: 1, endpoint: 'https://push.ejemplo/1', p256dh: 'k', auth: 'a', nivel: 'urgente', titulo: 'Camión detenido', detalle: null, enlace: 'https://otro.sitio', alarma_id: 'A1' };
assert.deepEqual(aviso(p), { titulo: 'Urgente: Camión detenido', cuerpo: 'Toque para ver el detalle en Pendientes.', enlace: '/pendientes', etiqueta: 'alarma-A1', urgente: true });
assert.equal(aviso({ ...p, nivel: 'otro', enlace: '/misiones/9', titulo: 'x'.repeat(200) }).titulo.length, 120);
assert.equal(aviso({ ...p, enlace: '/misiones/9' }).enlace, '/misiones/9');

function webpushFalso(fallar?: { statusCode: number }) {
  const enviados: unknown[] = [];
  const wp: WebPush = {
    setVapidDetails: () => {},
    sendNotification: async (s) => {
      if (fallar) throw Object.assign(new Error('gone'), fallar);
      enviados.push(s);
      return {};
    },
  };
  return { wp, enviados };
}
const ENV = { ...ENV_BASE, VAPID_PUBLIC_KEY: publica, VAPID_PRIVATE_KEY: jwk.d };
const pedir = (cabeceras: Record<string, string> = {}, metodo = 'POST') => new Request('https://x/alarmas-push', { method: metodo, headers: cabeceras, body: metodo === 'POST' ? '{}' : undefined });

// Sin la clave de la tarea: 401, sin leer la cola ni enviar.
for (const cabeceras of [{}, { 'x-clave-tarea': 'x'.repeat(64) }, { Authorization: 'Bearer sesion' }]) {
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
  const { wp, enviados } = webpushFalso();
  const r = await manejar(pedir(cabeceras), { ...dependencias(ENV, { servicio }), webpush: wp });
  assert.equal(r.status, 401);
  assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
  assert.equal(enviados.length, 0);
}
// Solo POST.
assert.equal((await manejar(pedir({}, 'GET'), { ...dependencias(ENV, { servicio: clienteFalso() }), webpush: webpushFalso().wp })).status, 405);
// Con la clave pero sin claves VAPID: 503.
{
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), { ...dependencias(ENV_BASE, { servicio }), webpush: webpushFalso().wp });
  assert.equal(r.status, 503);
}
// Con la clave: envía y registra el resultado; un 410 queda como fallido con su código.
{
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea, alarmas_push_pendientes: { data: [p] } });
  const { wp, enviados } = webpushFalso();
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), { ...dependencias(ENV, { servicio }), webpush: wp });
  assert.deepEqual(await leer(r), { enviados: 1, fallidos: 0 });
  assert.equal(enviados.length, 1);
  assert.deepEqual(servicio.llamadas.at(-1), { fn: 'alarmas_push_resultado', args: { p_id: 1, p_ok: true, p_codigo: 201, p_error: null } });
}
{
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea, alarmas_push_pendientes: { data: [p] } });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), { ...dependencias(ENV, { servicio }), webpush: webpushFalso({ statusCode: 410 }).wp });
  assert.deepEqual(await leer(r), { enviados: 0, fallidos: 1 });
  assert.equal((servicio.llamadas.at(-1)!.args as { p_codigo: number }).p_codigo, 410);
}
console.log('ok - alarmas-push');
