import { test } from 'node:test';
import assert from 'node:assert/strict';
import { kgConUltimo, leerUltimo, muyDistinto, pasoSiguiente } from '../src/lib/ultimoSaco.ts';
import { cantidad } from '../src/lib/existencias.ts';

const leer = (d: Record<string, string>) => (k: string) => d[k];

test('Último bulto · sin escribir nada no se declara nada', () => {
  assert.deepEqual(leerUltimo(leer({})), { ok: true, datos: null });
  assert.deepEqual(leerUltimo(leer({ respaldo_tipo: 'foto' })), { ok: true, datos: null });
});

test('Último bulto · el peso necesita respaldo y el respaldo necesita peso', () => {
  assert.equal(leerUltimo(leer({ kg_ultimo: '32,5' })).ok, false);
  assert.equal(leerUltimo(leer({ respaldo: 'ticket 1' })).ok, false);
  assert.equal(leerUltimo(leer({ kg_ultimo: '0', respaldo: 'ticket 1' })).ok, false);
  assert.equal(leerUltimo(leer({ kg_ultimo: 'abc', respaldo: 'ticket 1' })).ok, false);
});

test('Último bulto · lee la coma decimal y los campos de su lote', () => {
  const d = { kg_ultimo_a: '32,5', respaldo_tipo_a: 'foto', respaldo_a: ' foto 7 ' };
  assert.deepEqual(leerUltimo(leer(d), '_a'), { ok: true, datos: { kg_ultimo: 32.5, respaldo_tipo: 'foto', respaldo: 'foto 7' } });
  assert.deepEqual(leerUltimo(leer(d), '_b'), { ok: true, datos: null });
});

test('Último bulto · los kilos cambian solo por la diferencia del último, menor o mayor', () => {
  assert.equal(kgConUltimo(40, 50, 32.5), 1982.5);
  assert.equal(kgConUltimo(40, 50, null), 2000);
  assert.equal(kgConUltimo(40, 50, 50), 2000);
  assert.equal(kgConUltimo(40, 50, 54), 2004);
  assert.equal(kgConUltimo(40, 50, 325), 2000);
  assert.equal(kgConUltimo(0, 50, 32.5), 0);
});

test('Último bulto · no se concilia con kilos que sobran ni con un ajuste en espera', () => {
  assert.equal(pasoSiguiente({ estado: 'pendiente', sobrante_kg: 17.5, ajuste: null }), 'ajustar');
  assert.equal(pasoSiguiente({ estado: 'pendiente', sobrante_kg: 17.5, ajuste: 'rechazada' }), 'ajustar');
  assert.equal(pasoSiguiente({ estado: 'pendiente', sobrante_kg: 17.5, ajuste: 'pendiente' }), 'aprobar');
  assert.equal(pasoSiguiente({ estado: 'pendiente', sobrante_kg: -4, ajuste: null }), 'ajustar');
  assert.equal(pasoSiguiente({ estado: 'pendiente', sobrante_kg: 0, ajuste: 'aprobada' }), 'conciliar');
  assert.equal(pasoSiguiente({ estado: 'conciliado', sobrante_kg: 0, ajuste: null }), 'conciliado');
});

test('Último bulto · un peso muy distinto se confirma, y la confirmación viaja solo si se marcó', () => {
  assert.equal(muyDistinto(54, 50), false);
  assert.equal(muyDistinto(55, 50), false);
  assert.equal(muyDistinto(56, 50), true);
  assert.equal(muyDistinto(4.9, 50), true);
  assert.equal(muyDistinto(325, 50), false); // más del doble: se rechaza, no se confirma
  assert.equal(muyDistinto(null, 50), false);
  const d = { kg_ultimo: '60', respaldo: 'ticket 9' };
  assert.deepEqual(leerUltimo(leer({ ...d, ultimo_confirmado: 'si' })), { ok: true, datos: { kg_ultimo: 60, respaldo_tipo: 'ticket', respaldo: 'ticket 9', kg_ultimo_confirmado: true } });
  assert.deepEqual(leerUltimo(leer(d)), { ok: true, datos: { kg_ultimo: 60, respaldo_tipo: 'ticket', respaldo: 'ticket 9' } });
});

test('Existencias · lo que no llega a un saco se dice en kilos', () => {
  assert.equal(cantidad('saco_50', 17.5), '17,5 kg');
  assert.equal(cantidad('saco_50', 0), '0 sacos');
  assert.equal(cantidad('saco_50', 2000), '40 sacos');
});
