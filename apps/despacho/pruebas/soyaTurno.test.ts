import test from 'node:test';
import assert from 'node:assert/strict';
import { estadoSoya, leerSoya, textoSoya, type SoyaTurno } from '../src/lib/soyaTurno.ts';

const base: SoyaTurno = { aplica: true, puede: true, calculada_kg: 8505.2, silo: 'S-1', indicado: null, salidas: [{ silo: 'S-1', kg: 8505.2, calculada: true, siguio: false }], faltante_kg: 0, opciones: [] };
const nbsp = (s: string | null) => s?.replace(/\s/g, ' ');

test('dice de qué silos salió, también cuando fueron dos', () => {
  assert.equal(nbsp(textoSoya(base, 8505.2, 'S-1')), '8.505 kg de S-1');
  assert.equal(nbsp(textoSoya({ ...base, salidas: [{ silo: 'S-1', kg: 1000, calculada: true, siguio: false }, { silo: 'S-2', kg: 7505.2, calculada: true, siguio: true }] }, 8505.2, 'S-1')), '1.000 kg de S-1 y 7.505 kg de S-2');
  assert.equal(nbsp(textoSoya({ ...base, silo: 'S-2', salidas: [] }, 500, 'S-1')), '500 kg de S-2');
  assert.equal(nbsp(textoSoya(null, 500, 'S-1')), '500 kg de S-1');
  assert.equal(textoSoya(null, 0, 'S-1'), null);
});
test('avisa si un silo quedó en cero o si falta soya', () => {
  assert.equal(estadoSoya(base).tono, 'verde');
  assert.match(estadoSoya({ ...base, salidas: [...base.salidas!, { silo: 'S-2', kg: 10, calculada: true, siguio: true }] }).texto, /S-1 quedó sin saldo y el cálculo siguió en S-2/);
  assert.match(estadoSoya({ ...base, faltante_kg: 800 }).texto, /^Faltan 800/);
  assert.match(estadoSoya({ ...base, silo: 'S-2', indicado: { nota: 'x', registrado_en: '' } }).texto, /Salió de S-2/);
});
test('una parte sin kilos es un dato que falta', () => {
  assert.deepEqual(leerSoya('toda', 'a', null, 'Balanza'), { ok: true, kg: null });
  assert.deepEqual(leerSoya('toda', 'a', 500, 'Balanza'), { ok: true, kg: null });
  assert.deepEqual(leerSoya('parte', 'a', 500, 'Balanza'), { ok: true, kg: 500 });
  for (const kg of [null, 0, -1, NaN]) assert.equal((leerSoya('parte', 'a', kg, 'Balanza') as { campo?: string }).campo, 'kg');
  assert.equal((leerSoya('', 'a', null, 'Balanza') as { campo?: string }).campo, 'alcance');
  assert.equal((leerSoya('toda', '', null, 'Balanza') as { campo?: string }).campo, 'silo');
  assert.equal((leerSoya('toda', 'a', null, 'sí') as { campo?: string }).campo, 'nota');
});
