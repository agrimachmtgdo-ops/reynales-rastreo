import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';

// importarPedidos.ts importa './pedidos' sin extensión (estilo Next): se resuelve agregando «.ts».
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(especificador, contexto, siguiente) {
  try { return await siguiente(especificador, contexto); }
  catch (e) {
    if (especificador.startsWith('.') && !especificador.endsWith('.ts')) return siguiente(especificador + '.ts', contexto);
    throw e;
  }
}`));
const { leerPrioridad, porPrioridad, rangoPrioridad } = await import('../src/lib/pedidos.ts');
const { leerPedidos } = await import('../src/lib/importarPedidos.ts');

test('el orden de despacho es urgente, alta y normal; sin dato cuenta como normal', () => {
  assert.deepEqual(['urgente', 'alta', 'normal', null, undefined].map(rangoPrioridad), [0, 1, 2, 2, 2]);
});

test('ordenar por prioridad conserva el orden previo dentro de cada nivel', () => {
  const camiones = [
    { placa: 'A', p: 'normal', espera: 300 },
    { placa: 'B', p: 'urgente', espera: 10 },
    { placa: 'C', p: null, espera: 500 },
    { placa: 'D', p: 'alta', espera: 60 },
    { placa: 'E', p: 'urgente', espera: 90 },
  ];
  const orden = [...camiones].sort(porPrioridad((c) => c.p, (a, b) => b.espera - a.espera)).map((c) => c.placa);
  // La prioridad pasa por encima del tiempo de espera; dentro de cada nivel, el que más espera primero.
  assert.deepEqual(orden, ['E', 'B', 'D', 'C', 'A']);
});

test('lee la prioridad escrita a mano o en Excel', () => {
  assert.equal(leerPrioridad(''), 'normal');
  assert.equal(leerPrioridad(null), 'normal');
  assert.equal(leerPrioridad('Normal'), 'normal');
  assert.equal(leerPrioridad(' ALTA '), 'alta');
  assert.equal(leerPrioridad('Prioridad alta'), 'alta');
  assert.equal(leerPrioridad('Urgente'), 'urgente');
  assert.equal(leerPrioridad('mañana'), null);
});

const clientes = [{ id: 'c1', razon_social: 'Molinos Rosa Blanca', nit_ruc: '123' }];
const ubicaciones = [{ id: 'u1', nombre: 'Desaguadero', ciudad: 'Desaguadero' }];

test('importar: la columna Prioridad es opcional y vale la más alta de las filas del pedido', () => {
  const filas = [
    ['OC', 'Cliente', 'Producto', 'Incoterm', 'Destino', 'Toneladas', 'Fecha de entrega', 'Prioridad', 'Motivo de prioridad'],
    ['A-1', 'Molinos Rosa Blanca', 'Harina', 'CPT', 'Desaguadero', 145, '10/12/2026', '', ''],
    ['A-1', 'Molinos Rosa Blanca', 'Harina', 'CPT', 'Desaguadero', 145, '17/12/2026', 'Urgente', 'Cliente sin stock'],
    ['B-2', 'Molinos Rosa Blanca', 'Harina', 'CPT', 'Desaguadero', 29, '20/12/2026', 'Alta', ''],
    ['C-3', 'Molinos Rosa Blanca', 'Harina', 'CPT', 'Desaguadero', 29, '22/12/2026', 'pronto', ''],
  ];
  const r = leerPedidos(filas, clientes, ubicaciones);
  assert.equal(r.error, null);
  const [a, b, c] = r.pedidos;
  assert.equal(a!.prioridad, 'urgente');
  assert.equal(a!.motivoPrioridad, 'Cliente sin stock');
  assert.equal(a!.envios.length, 2);
  assert.equal(b!.prioridad, 'alta');
  assert.equal(b!.motivoPrioridad, null);
  assert.match(c!.errores.join(' '), /prioridad «pronto» no es válida/);
});

test('importar: sin columna Prioridad todos quedan en normal', () => {
  const r = leerPedidos([
    ['Cliente', 'Producto', 'Incoterm', 'Destino', 'Toneladas', 'Fecha de entrega'],
    ['Molinos Rosa Blanca', 'Harina', 'CPT', 'Desaguadero', 29, '10/12/2026'],
  ], clientes, ubicaciones);
  assert.equal(r.pedidos[0]!.prioridad, 'normal');
  assert.deepEqual(r.pedidos[0]!.errores, []);
});
