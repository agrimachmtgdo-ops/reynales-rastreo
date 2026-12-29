import { test } from 'node:test';
import assert from 'node:assert/strict';
import { responderArchivo } from '../src/lib/enlaceArchivo.ts';

const responde = (status: number) => (async () => new Response('x', { status })) as typeof fetch;

test('con el archivo en su sitio lleva al enlace firmado, sin guardarlo', async () => {
  let rango = '';
  const r = await responderArchivo('https://archivos.test/f?token=1', (async (_: string, o: RequestInit) => { rango = new Headers(o.headers).get('Range') ?? ''; return new Response('x', { status: 206 }); }) as unknown as typeof fetch);
  assert.equal(r.status, 302);
  assert.equal(r.headers.get('location'), 'https://archivos.test/f?token=1');
  assert.equal(r.headers.get('cache-control'), 'no-store');
  assert.equal(rango, 'bytes=0-0', 'no descarga el archivo entero para comprobarlo');
});

test('si el archivo falta lo dice y no redirige', async () => {
  for (const estado of [400, 404, 500]) {
    const r = await responderArchivo('https://archivos.test/f?token=1', responde(estado));
    assert.equal(r.status, 404);
    assert.equal(r.headers.get('location'), null);
    assert.match(await r.text(), /falta en el almacenamiento/);
  }
});

test('si el almacenamiento no responde, no da por perdido el archivo', async () => {
  for (const pedir of [responde(503), (async () => { throw new Error('sin red'); }) as typeof fetch]) {
    const r = await responderArchivo('https://archivos.test/f?token=1', pedir);
    assert.equal(r.status, 503);
    assert.doesNotMatch(await r.text(), /falta/);
  }
  assert.equal((await responderArchivo(null, responde(200))).status, 404);
});
