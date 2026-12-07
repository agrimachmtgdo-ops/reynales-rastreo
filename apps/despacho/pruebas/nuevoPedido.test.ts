import { test } from 'node:test';
import assert from 'node:assert/strict';
import { nombreCortoLugar, nombreLugar, pedidosParecidos, toneladasSinProgramar } from '../src/lib/nuevoPedido.ts';

test('nombreLugar agrega el país sin repetirlo', () => {
  assert.equal(nombreLugar({ nombre: 'Desaguadero (Perú)', ciudad: 'Desaguadero', pais: 'PE' }), 'Desaguadero, Perú');
  assert.equal(nombreLugar({ nombre: 'Paso fronterizo Desaguadero', ciudad: 'Desaguadero', pais: 'PE' }), 'Paso fronterizo Desaguadero, Perú');
  assert.equal(nombreLugar({ nombre: 'El Alto', ciudad: null, pais: 'BO' }), 'El Alto, Bolivia');
  assert.equal(nombreLugar({ nombre: 'Puerto', ciudad: null, pais: 'XX' }), 'Puerto, XX');
});

test('nombreCortoLugar usa la ciudad o el nombre sin país', () => {
  assert.equal(nombreCortoLugar({ nombre: 'Paso fronterizo Desaguadero', ciudad: 'Desaguadero', pais: 'PE' }), 'Desaguadero');
  assert.equal(nombreCortoLugar({ nombre: 'Arica (Chile)', ciudad: null, pais: 'CL' }), 'Arica');
});

test('toneladasSinProgramar descuenta solo envíos vivos', () => {
  const p = { id: '1', codigo: 'PED-A', cliente_id: 'c', producto: 'Harina', toneladas: '290', envios: [
    { toneladas: '145', estado: 'confirmado' }, { toneladas: 29, estado: 'cancelado' }, { toneladas: null, estado: 'planificado' },
  ] };
  assert.equal(toneladasSinProgramar(p), 145);
  assert.equal(toneladasSinProgramar({ ...p, envios: null }), 290);
  assert.equal(toneladasSinProgramar({ ...p, envios: [{ toneladas: 300, estado: 'confirmado' }] }), 0);
});

test('pedidosParecidos: mismo cliente y producto, sin el propio', () => {
  const lista = [
    { id: '1', codigo: 'PED-A', cliente_id: 'c1', producto: 'Harina Integral', toneladas: 290 },
    { id: '2', codigo: 'PED-B', cliente_id: 'c1', producto: 'Soya en grano', toneladas: 100 },
    { id: '3', codigo: 'PED-C', cliente_id: 'c2', producto: 'Harina Integral', toneladas: 50 },
  ];
  assert.deepEqual(pedidosParecidos(lista, 'c1', ' harina integral ').map((p) => p.codigo), ['PED-A']);
  assert.deepEqual(pedidosParecidos(lista, 'c1', 'Harina Integral', '1'), []);
  assert.deepEqual(pedidosParecidos(lista, '', 'Harina Integral'), []);
  assert.deepEqual(pedidosParecidos(lista, 'c1', ''), []);
});
