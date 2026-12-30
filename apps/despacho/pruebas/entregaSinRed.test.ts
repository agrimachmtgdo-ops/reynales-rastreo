import { register } from 'node:module';
import { beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { entregaSeReintenta, esperaAlChofer } from '../../chofer/src/reintento.ts';

// T12 (parte comprobable sin teléfono): la entrega confirmada sin señal sobrevive al reinicio de la app, se registra una vez con la hora
// en que se confirmó y sus fotos quedan en cola hasta que el servidor las confirma. Falta el ensayo físico en un teléfono.
register('./cargadorChofer.mjs', import.meta.url);

type Guardado = { estado: Record<string, string>; fotos: { ruta: string }[]; archivos: Set<string> };
const g = globalThis as unknown as { telefono: Guardado; servidor: { rpc: (n: string, p: Record<string, unknown>) => Promise<unknown>; upload: (r: string) => Promise<unknown> } };
let arranque = 0;
/** Abre la app desde cero: solo queda lo guardado en el aparato. */
const abrirApp = async () => {
  const v = `?v=${++arranque}`;
  const envio = await import(`../../chofer/src/envio.ts${v}`) as typeof import('../../chofer/src/envio.ts');
  const estado = await import(`../../chofer/src/estado.ts${v}`) as typeof import('../../chofer/src/estado.ts');
  const fotos = await import(`../../chofer/src/fotosEntrega.ts${v}`) as typeof import('../../chofer/src/fotosEntrega.ts');
  return { ...envio, ...estado, ...fotos };
};
const CONFIRMADA = Date.now() - 3 * 3_600_000;
const pendiente = { a: 'viaje-1', datos: { recibido_por: 'Recepción de prueba' }, fotos: [{ ruta: 'm/entrega-1.jpg', archivo: 'doc/1.jpg' }, { ruta: 'm/entrega-2.jpg', archivo: 'doc/2.jpg' }], soloWifi: false, t: CONFIRMADA };

beforeEach(() => {
  g.telefono = { estado: {}, fotos: [], archivos: new Set(['doc/1.jpg', 'doc/2.jpg']) };
});

test('T12: sin red, reinicio y reconexión: una sola entrega, con su hora, y las fotos en cola', async () => {
  const llamadas: { n: string; p: Record<string, unknown> }[] = [];
  g.servidor = { rpc: async (n, p) => { llamadas.push({ n, p }); return { data: null, error: { message: 'Network request failed' } }; }, upload: async () => ({ error: { message: 'Network request failed' } }) };
  let app = await abrirApp();
  await app.guardarEstado({ entregaPendiente: pendiente });
  assert.equal(await app.enviarEntregaPendiente(), false);

  app = await abrirApp();
  assert.deepEqual((await app.leerEstado()).entregaPendiente, pendiente, 'la entrega sigue guardada después de reiniciar');
  assert.equal(g.telefono.archivos.size, 2, 'y sus fotos también');

  llamadas.length = 0;
  g.servidor.rpc = async (n, p) => { llamadas.push({ n, p }); return { data: { id: 'x' }, error: null }; };
  assert.equal(await app.enviarEntregaPendiente(), true);
  assert.equal(await app.enviarEntregaPendiente(), false, 'ya no queda nada por enviar');
  assert.equal(llamadas.length, 1);
  assert.equal(llamadas[0]!.p.p_hora_dispositivo, new Date(CONFIRMADA).toISOString());
  assert.ok(Math.abs(Number((llamadas[0]!.p.p_datos as { retraso_s: number }).retraso_s) - 10_800) <= 2, 'el servidor recibe el retraso real');
  assert.equal(await app.contarFotosPendientes(), 2, 'la entrega no espera a las fotos, y se ve cuántas faltan');
});

test('T12: una foto se borra del teléfono solo cuando el servidor la confirma', async () => {
  let falla = true;
  g.servidor = {
    rpc: async (n, p) => (n === 'foto_entrega_subida' && falla && p.p_ruta === 'm/entrega-2.jpg' ? { error: { message: 'Network request failed' } } : { data: {}, error: null }),
    upload: async () => ({ error: null }),
  };
  let app = await abrirApp();
  await app.guardarEstado({ entregaPendiente: pendiente });
  await app.enviarEntregaPendiente();
  assert.equal(await app.subirFotosPendientes(), 1);
  assert.deepEqual([...g.telefono.archivos], ['doc/2.jpg']);
  app = await abrirApp();
  falla = false;
  // La foto ya había llegado al almacenamiento antes del corte: se sigue con la confirmación.
  g.servidor.upload = async () => ({ error: { message: 'The resource already exists' } });
  assert.equal(await app.subirFotosPendientes(), 0);
  assert.equal(g.telefono.archivos.size, 0);
});

test('T12: solo un rechazo revisado por el servidor descarta la entrega guardada, y se avisa al chofer', async () => {
  for (const e of [{ message: 'Network request failed' }, { code: '57014', message: 'timeout' }, { code: 'PGRST301', message: 'JWT expired' }]) assert.equal(entregaSeReintenta(e), true, e.message);
  for (const code of ['P0001', '42501', '23505', '22P02']) assert.equal(entregaSeReintenta({ code }), false, code);
  assert.equal(esperaAlChofer({ code: 'P0001', message: 'Debe aceptar la política de rastreo primero' }), true);
  g.servidor = { rpc: async () => ({ error: { code: 'P0001', message: 'Debe aceptar la política de rastreo primero' } }), upload: async () => ({ error: null }) };
  const app = await abrirApp();
  await app.guardarEstado({ entregaPendiente: pendiente });
  await app.enviarEntregaPendiente();
  assert.ok((await app.leerEstado()).entregaPendiente, 'mientras acepta la política, la entrega espera');
  g.servidor.rpc = async () => ({ error: { code: 'P0001', message: 'La entrega de este camión ya está registrada.' } });
  await app.enviarEntregaPendiente();
  const e = await app.leerEstado();
  assert.equal(e.entregaPendiente, null);
  assert.match(e.avisoChofer ?? '', /Avise a despacho/);
});
