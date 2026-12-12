// Pruebas de «whatsapp-enviar»: node --experimental-strip-types supabase/functions/whatsapp-enviar/manejador.test.ts
// Control de acceso:
//  · «fuera_horario», «proforma_respuestas» y «contrato_copias»: solo pg_cron (cabecera x-clave-tarea).
//  · «contrato_codigo»: pública por diseño (página /f/ del cliente, sin sesión); la base valida el enlace
//    y limita los pedidos (contrato_codigo_generar), y el código va solo al número del enlace.
//  · El resto: sesión del panel (Bearer) + acceso a la conversación (wa_exigir) + permiso de envío.
import { strict as assert } from 'node:assert';
import { CLAVE_TAREA, claveTarea, clienteFalso, conFetch, dependencias, ENV_BASE, fetchProhibido, leer } from '../_pruebas/falsos.ts';
import { clavePublica, manejar, textoPlantilla } from './manejador.ts';

// Texto de una plantilla con sus parámetros.
const pl = { name: 'saludo', language: 'es', status: 'APPROVED', category: 'UTILITY', components: [{ type: 'BODY', text: 'Hola {{1}}, su pedido {{2}} sale {{3}}.' }] };
assert.equal(textoPlantilla(pl, ['Ana', 'P-1']), 'Hola Ana, su pedido P-1 sale {{3}}.');
assert.equal(textoPlantilla(undefined, []), 'Plantilla ');
assert.equal(clavePublica((k) => (k === 'SUPABASE_PUBLISHABLE_KEYS' ? '{"default":"pub"}' : undefined)), 'pub');

const ENV = { ...ENV_BASE, D360_API_KEY: 'clave-d360' };
const CONV = '33333333-3333-4333-8333-333333333333';
const pedir = (cuerpo: unknown, cabeceras: Record<string, string> = {}, metodo = 'POST') =>
  new Request('https://x/whatsapp-enviar', { method: metodo, headers: cabeceras, body: metodo === 'POST' ? (typeof cuerpo === 'string' ? cuerpo : JSON.stringify(cuerpo)) : undefined });
const enviado = () => new Response(JSON.stringify({ messages: [{ id: 'wamid.OK' }] }), { status: 200 });

await conFetch(fetchProhibido, async () => {
  const base = () => dependencias(ENV, { servicio: clienteFalso({ clave_tarea_valida: claveTarea }) });
  assert.equal((await manejar(pedir(null, {}, 'GET'), base())).status, 405);
  assert.equal((await manejar(pedir({ accion: 'texto' }), dependencias(ENV_BASE, { servicio: clienteFalso() }))).status, 503);
  assert.equal((await manejar(pedir('{roto'), base())).status, 400);

  // Acciones de pg_cron sin la clave (o con una sesión en su lugar): 401, sin leer pendientes.
  for (const accion of ['fuera_horario', 'proforma_respuestas', 'contrato_copias']) {
    for (const cabeceras of [{}, { Authorization: 'Bearer sesion' }, { 'x-clave-tarea': 'q'.repeat(64) }]) {
      const servicio = clienteFalso({ clave_tarea_valida: claveTarea });
      const r = await manejar(pedir({ accion }, cabeceras), dependencias(ENV, { servicio }));
      assert.equal(r.status, 401, `${accion} sin clave`);
      assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['clave_tarea_valida']);
    }
  }

  // Código para firmar (público): enlace con formato inválido → 400 sin tocar la base;
  // enlace válido → lo decide la base (aquí «limitado») y no se envía nada.
  {
    const servicio = clienteFalso({ contrato_codigo_generar: { data: { estado: 'limitado' } } });
    assert.equal((await manejar(pedir({ accion: 'contrato_codigo', token: 'corto' }), dependencias(ENV, { servicio }))).status, 400);
    assert.equal(servicio.llamadas.length, 0);
    const r = await manejar(pedir({ accion: 'contrato_codigo', token: 'a'.repeat(32) }), dependencias(ENV, { servicio }));
    assert.deepEqual(await leer(r), { estado: 'limitado' });
    assert.deepEqual(servicio.llamadas.map((l) => l.fn), ['contrato_codigo_generar']);
  }

  // Acciones del panel sin sesión, con cabecera que no es Bearer o con sesión inválida: 401.
  for (const accion of ['texto', 'plantilla', 'plantillas', 'proforma', 'contrato']) {
    assert.equal((await manejar(pedir({ accion, conversacion: CONV, texto: 'hola' }), base())).status, 401);
    assert.equal((await manejar(pedir({ accion, conversacion: CONV, texto: 'hola' }, { Authorization: 'Basic abc' }), base())).status, 401);
    const sinUsuario = dependencias(ENV, { servicio: clienteFalso(), usuario: clienteFalso({}, { usuario: null }) });
    assert.equal((await manejar(pedir({ accion, conversacion: CONV, texto: 'hola' }, { Authorization: 'Bearer jwt' }), sinUsuario)).status, 401);
  }
  // Con sesión pero sin permiso de envío (por ejemplo, un chofer anónimo o modo de prueba): 403.
  {
    const usuario = clienteFalso({ wa_puede_enviar: { data: false }, wa_puede_atender: { data: false } }, { usuario: { id: 'u1' } });
    const deps = dependencias(ENV, { servicio: clienteFalso(), usuario });
    assert.equal((await manejar(pedir({ accion: 'texto', conversacion: CONV, texto: 'hola' }, { Authorization: 'Bearer jwt' }), deps)).status, 403);
    assert.equal((await manejar(pedir({ accion: 'plantillas' }, { Authorization: 'Bearer jwt' }), deps)).status, 403);
  }
  // Con permiso de envío pero sin acceso a esa conversación: 403.
  {
    const usuario = clienteFalso({ wa_puede_enviar: { data: true }, wa_exigir: { error: { message: 'Sin acceso', code: '42501' } } }, { usuario: { id: 'u1' } });
    const r = await manejar(pedir({ accion: 'texto', conversacion: CONV, texto: 'hola' }, { Authorization: 'Bearer jwt' }), dependencias(ENV, { servicio: clienteFalso(), usuario }));
    assert.equal(r.status, 403);
  }
  // Fuera de la ventana de 24 h no se envía texto libre.
  {
    const usuario = clienteFalso({ wa_puede_enviar: { data: true } }, { usuario: { id: 'u1' } });
    const servicio = clienteFalso({}, { tablas: { wa_conversaciones: { telefono: '59170000000', ultimo_entrante_en: '2020-01-01T00:00:00Z' } } });
    const r = await manejar(pedir({ accion: 'texto', conversacion: CONV, texto: 'hola' }, { Authorization: 'Bearer jwt' }), dependencias(ENV, { servicio, usuario }));
    assert.equal(r.status, 400);
    assert.match(String((await leer(r)).error), /24 h/);
  }
});

// Texto dentro de la ventana: se envía y se registra con el usuario de la sesión.
await conFetch(enviado, async (pedidos) => {
  const usuario = clienteFalso({ wa_puede_enviar: { data: true } }, { usuario: { id: 'u1' } });
  const servicio = clienteFalso({}, { tablas: { wa_conversaciones: { telefono: '59170000000', ultimo_entrante_en: new Date().toISOString() } } });
  const r = await manejar(pedir({ accion: 'texto', conversacion: CONV, texto: '  hola  ' }, { Authorization: 'Bearer jwt' }), dependencias(ENV, { servicio, usuario }));
  assert.deepEqual(await leer(r), { ok: true, id: 'wamid.OK' });
  assert.equal(pedidos.length, 1);
  assert.deepEqual(JSON.parse(String(pedidos[0]!.init!.body)).text, { body: 'hola', preview_url: false });
  assert.deepEqual(servicio.llamadas.at(-1)!.args, { p_conversacion: CONV, p_wa_id: 'wamid.OK', p_tipo: 'text', p_texto: 'hola', p_usuario: 'u1' });
});
// Mensaje fuera de horario con la clave de la tarea.
await conFetch(enviado, async () => {
  const servicio = clienteFalso({ clave_tarea_valida: claveTarea, wa_fuera_horario_pendientes: { data: [{ conversacion_id: CONV, telefono: '591', texto: 'Le respondemos mañana.' }] } });
  const r = await manejar(pedir({ accion: 'fuera_horario' }, { 'x-clave-tarea': CLAVE_TAREA }), dependencias(ENV, { servicio }));
  assert.deepEqual(await leer(r), { enviados: 1, errores: 0 });
  assert.equal((servicio.llamadas.at(-1)!.args as { p_automatico: boolean }).p_automatico, true);
});
console.log('ok - whatsapp-enviar');
