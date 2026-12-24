import { test } from 'node:test';
import assert from 'node:assert/strict';
import { estadoHisExt } from '../src/lib/hisExt.ts';

test('lo no declarado se muestra como pendiente, nunca como cero', () => {
  const e = estadoHisExt({ aplica: true, registrado_kg: 0, pendiente_kg: 5000 });
  assert.equal(e.tono, 'oro');
  assert.match(e.texto, /^Por declarar: hasta 5\.000/);
});
test('un registro parcial muestra lo registrado y lo que falta', () => {
  assert.match(estadoHisExt({ aplica: true, registrado_kg: 2700, pendiente_kg: 2300 }).texto, /^Registrado 2\.700 kg\. Por declarar: hasta 2\.300/);
});
test('la constancia distingue lo usado de no se usó', () => {
  const c = { nota: null, registrado_en: '2026-01-01T00:00:00Z', registrado_kg: 0 };
  assert.match(estadoHisExt({ aplica: true, registrado_kg: 0, pendiente_kg: 0, confirmacion: c }).texto, /no se usó/);
  assert.match(estadoHisExt({ aplica: true, registrado_kg: 900, pendiente_kg: 0, confirmacion: c }).texto, /se usaron 900/);
});
