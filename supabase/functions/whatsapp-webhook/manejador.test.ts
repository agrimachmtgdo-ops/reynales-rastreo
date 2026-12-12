// Pruebas de «whatsapp-webhook»: node --experimental-strip-types supabase/functions/whatsapp-webhook/manejador.test.ts
// Control de acceso: solo entra un aviso con la cabecera x-clave-webhook (360dialog) o la firma de Meta.
import { strict as assert } from 'node:assert';
import { createHmac } from 'node:crypto';
import { clienteFalso, dependencias, ENV_BASE, leer } from '../_pruebas/falsos.ts';
import { autorizado, iguales, manejar, verificarMeta } from './manejador.ts';

const CLAVE = 'w'.repeat(32);
const SECRETO = 'secreto-de-la-app';
const aviso = JSON.stringify({ entry: [{ changes: [{ value: { messages: [{ id: 'wamid.1' }] } }] }] });
const pedir = (cabeceras: Record<string, string>, cuerpo = aviso, metodo = 'POST') =>
  new Request('https://ejemplo.supabase.co/functions/v1/whatsapp-webhook', { method: metodo, headers: cabeceras, body: metodo === 'POST' ? cuerpo : undefined });
const firma = (cuerpo: string, secreto = SECRETO) => 'sha256=' + createHmac('sha256', secreto).update(cuerpo).digest('hex');
const entorno = (extra: Record<string, string>) => (k: string) => ({ ...ENV_BASE, ...extra } as Record<string, string>)[k];

// Comparación de textos.
assert.equal(iguales('abc', 'abc'), true);
assert.equal(iguales('abc', 'abd'), false);
assert.equal(iguales('abc', 'abcd'), false);

// Sin secretos configurados se rechaza todo, aunque traiga cabeceras.
assert.equal(await autorizado(pedir({ 'x-clave-webhook': CLAVE }), aviso, entorno({})), false);
// Clave del webhook: correcta, incorrecta y demasiado corta (menos de 24 caracteres no se acepta nunca).
assert.equal(await autorizado(pedir({ 'x-clave-webhook': CLAVE }), aviso, entorno({ WHATSAPP_WEBHOOK_CLAVE: CLAVE })), true);
assert.equal(await autorizado(pedir({ 'x-clave-webhook': CLAVE.slice(1) + 'x' }), aviso, entorno({ WHATSAPP_WEBHOOK_CLAVE: CLAVE })), false);
assert.equal(await autorizado(pedir({ 'x-clave-webhook': 'corta' }), aviso, entorno({ WHATSAPP_WEBHOOK_CLAVE: 'corta' })), false);
// Firma de Meta: válida, de otro cuerpo, con otro secreto y sin el prefijo sha256=.
const envMeta = entorno({ WHATSAPP_APP_SECRET: SECRETO });
assert.equal(await autorizado(pedir({ 'x-hub-signature-256': firma(aviso) }), aviso, envMeta), true);
assert.equal(await autorizado(pedir({ 'x-hub-signature-256': firma(aviso).toUpperCase().replace('SHA256=', 'sha256=') }), aviso, envMeta), true);
assert.equal(await autorizado(pedir({ 'x-hub-signature-256': firma('{"otro":1}') }), aviso, envMeta), false);
assert.equal(await autorizado(pedir({ 'x-hub-signature-256': firma(aviso, 'otro') }), aviso, envMeta), false);
assert.equal(await autorizado(pedir({ 'x-hub-signature-256': firma(aviso).slice(7) }), aviso, envMeta), false);

// Verificación GET de Meta.
const getMeta = (token: string) => new Request(`https://x/whatsapp-webhook?hub.mode=subscribe&hub.verify_token=${token}&hub.challenge=123`);
const rOk = verificarMeta(getMeta('tok'), entorno({ WHATSAPP_VERIFY_TOKEN: 'tok' }));
assert.equal(rOk.status, 200);
assert.equal(await rOk.text(), '123');
assert.equal(verificarMeta(getMeta('malo'), entorno({ WHATSAPP_VERIFY_TOKEN: 'tok' })).status, 403);
assert.equal(verificarMeta(getMeta(''), entorno({})).status, 403);

// Manejador completo.
{
  const servicio = clienteFalso({ wa_registrar_evento: { data: 1 } });
  const deps = dependencias({ ...ENV_BASE, WHATSAPP_WEBHOOK_CLAVE: CLAVE }, { servicio });
  // Sin autorización: 401 y no toca la base.
  const r401 = await manejar(pedir({}), deps);
  assert.equal(r401.status, 401);
  assert.equal(servicio.llamadas.length, 0);
  assert.equal(deps.creados.length, 0);
  // Método no permitido y aviso demasiado grande.
  assert.equal((await manejar(new Request('https://x', { method: 'PUT', body: '{}' }), deps)).status, 405);
  assert.equal((await manejar(pedir({ 'x-clave-webhook': CLAVE }, 'x'.repeat(2_000_001)), deps)).status, 413);
  // Con la clave: JSON inválido o con forma inesperada → 400.
  assert.equal((await manejar(pedir({ 'x-clave-webhook': CLAVE }, '{no es json'), deps)).status, 400);
  assert.equal((await manejar(pedir({ 'x-clave-webhook': CLAVE }, '[1,2]'), deps)).status, 400);
  assert.equal(servicio.llamadas.length, 0);
  // Aviso válido: se guarda con wa_registrar_evento.
  const r = await manejar(pedir({ 'x-clave-webhook': CLAVE }), deps);
  assert.equal(r.status, 200);
  assert.deepEqual(await leer(r), { ok: true, mensajes: 1 });
  assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['wa_registrar_evento']);
  assert.deepEqual(servicio.llamadas[0]!.args, { p_cuerpo: JSON.parse(aviso) });
}
{
  // Si la base falla, se anota el aviso fallido y se responde 500 (el proveedor reintenta).
  const servicio = clienteFalso({ wa_registrar_evento: { error: { message: 'caída' } } });
  const deps = dependencias({ ...ENV_BASE, WHATSAPP_APP_SECRET: SECRETO }, { servicio });
  const r = await manejar(pedir({ 'x-hub-signature-256': firma(aviso) }), deps);
  assert.equal(r.status, 500);
  assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['wa_registrar_evento', 'wa_evento_fallido']);
}
console.log('ok - whatsapp-webhook');
