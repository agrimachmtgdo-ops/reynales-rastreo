import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoRespaldo, estadoHisExt } from '../src/lib/hisExt.ts';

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

test('lo guardado después del cierre pide respaldo y dice quién lo da', () => {
  const x = { movimiento_id: 'm', lote: 'QP-1', silo: 'Q-H1', kg: 700, guardado_en: '2026-01-01T00:00:00Z', por: null, producido: '2026-01-01' };
  assert.equal(avisoRespaldo(undefined), null, 'sin la migración no se muestra nada');
  assert.equal(avisoRespaldo({ aplica: false, tardios: [x] }), null);
  assert.equal(avisoRespaldo({ aplica: true, tardios: [] }), null);
  assert.match(avisoRespaldo({ aplica: true, tardios: [x], puede: true, autoriza: true })!, /^Un ingreso se guardó después del cierre y no se puede declarar sin respaldo\. Escriba la hora/);
  assert.match(avisoRespaldo({ aplica: true, tardios: [x, x], puede: false, autoriza: true })!, /^2 ingresos .*lo da otra persona/);
  assert.match(avisoRespaldo({ aplica: true, tardios: [x], puede: false, autoriza: false })!, /no haya registrado el turno/);
});
