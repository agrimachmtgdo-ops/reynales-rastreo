// Pruebas de «whatsapp-media»: node --experimental-strip-types supabase/functions/whatsapp-media/manejador.test.ts
// Control de acceso: solo la tarea de pg_cron (cabecera x-clave-tarea). Lógica: descarga desde 360dialog.
import { strict as assert } from 'node:assert';
import { CLAVE_TAREA, claveTarea, clienteFalso, conFetch, dependencias, ENV_BASE, fetchProhibido, leer } from '../_pruebas/falsos.ts';
import { bajar, extension, manejar, type Pendiente } from './manejador.ts';

// Extensión del archivo: por tipo, por nombre o «bin».
assert.equal(extension('image/jpeg', null), 'jpg');
assert.equal(extension('application/x-raro', 'Lista Empaque.XLSX'), 'xlsx');
assert.equal(extension('application/x-raro', 'sin-extension'), 'bin');

const p: Pendiente = { id: 'm1', conversacion_id: 'c1', media_id: '123/456', media_mime: 'image/jpeg', nombre_archivo: null, tipo: 'image' };
const D360 = 'https://waba-v2.360dialog.io';
const json = (cuerpo: unknown, estado = 200) => new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });

// Descarga correcta: consulta el archivo (id codificado) y lo baja cambiando el dominio de Meta por 360dialog.
await conFetch((url) => url.endsWith('/123%2F456')
  ? json({ url: 'https://lookaside.fbsbx.com/whatsapp/abc', mime_type: 'image/png', file_size: 3 })
  : new Response(new Uint8Array([1, 2, 3]), { status: 200 }), async (pedidos) => {
  const r = await bajar(p, 'clave');
  assert.equal(r.estado, 'ok');
  assert.deepEqual(pedidos.map((x) => x.url), [`${D360}/123%2F456`, `${D360}/whatsapp/abc`]);
  assert.equal((pedidos[0]!.init!.headers as Record<string, string>)['D360-API-KEY'], 'clave');
});
// 429 o clave rechazada → detener la vuelta; 404 → ya no disponible; enlace de otro dominio → fallido.
await conFetch(() => json({}, 429), async () => assert.equal((await bajar(p, 'k')).estado, 'detener'));
await conFetch(() => json({}, 401), async () => assert.equal((await bajar(p, 'k')).estado, 'detener'));
await conFetch(() => json({}, 404), async () => assert.equal((await bajar(p, 'k')).estado, 'no_disponible'));
await conFetch(() => json({ url: 'https://malicioso.ejemplo/x' }), async (pedidos) => {
  assert.equal((await bajar(p, 'k')).estado, 'fallido');
  assert.equal(pedidos.length, 1); // no sigue un enlace ajeno con la clave de 360dialog
});
await conFetch(() => json({ url: 'https://lookaside.fbsbx.com/x', file_size: 60 * 1024 * 1024 }), async () =>
  assert.equal((await bajar(p, 'k')).estado, 'no_disponible'));
await conFetch(() => { throw new Error('sin red'); }, async () => assert.equal((await bajar(p, 'k')).estado, 'fallido'));

const pedir = (cabeceras: Record<string, string> = {}) => new Request('https://x/whatsapp-media', { method: 'POST', headers: cabeceras, body: '{}' });
const ENV = { ...ENV_BASE, D360_API_KEY: 'clave-d360' };

// Sin la clave de la tarea: 401, sin tomar la cola ni llamar a 360dialog.
await conFetch(fetchProhibido, async () => {
  for (const cabeceras of [{}, { 'x-clave-tarea': 'y'.repeat(64) }, { Authorization: 'Bearer sesion' }]) {
    const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
    const r = await manejar(pedir(cabeceras), dependencias(ENV, { servicio }));
    assert.equal(r.status, 401);
    assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
  }
  // Con la clave pero sin D360_API_KEY: 503 y no toma nada de la cola.
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
  assert.equal((await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV_BASE, { servicio }))).status, 503);
  assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
});
// Con la clave: baja, guarda en «whatsapp» y marca el resultado.
await conFetch((url) => url.includes('lookaside') || url.endsWith('/abc') ? new Response(new Uint8Array([9])) : json({ url: 'https://lookaside.fbsbx.com/abc', mime_type: 'application/pdf' }), async () => {
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea, wa_media_pendientes: { data: [p] } });
  const r = await manejar(pedir({ 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV, { servicio }));
  assert.deepEqual(await leer(r), { descargados: 1, no_disponibles: 0, fallidos: 0 });
  assert.equal(servicio.almacen[0]!.cubo, 'whatsapp');
  assert.equal(servicio.almacen[0]!.args[0], 'c1/m1.pdf');
  assert.deepEqual(servicio.llamadas.at(-1), { fn: 'wa_media_resultado', args: { p_id: 'm1', p_estado: 'descargado', p_ruta: 'c1/m1.pdf', p_bytes: 1 } });
});
console.log('ok - whatsapp-media');
