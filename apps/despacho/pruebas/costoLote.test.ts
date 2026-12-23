import test from 'node:test';
import assert from 'node:assert/strict';
import { leerPartes, mesValido, porAsignar, situacion, sumarMeses, uso, type Mes } from '../src/lib/costoLote.ts';

test('F8 · mes de la dirección: solo el primer día de un mes real; si no, el actual', () => {
  assert.equal(mesValido('2026-11-01', '2026-12-23'), '2026-11-01');
  for (const m of [undefined, '2026-13-01', '2026-11-15', "2026-11-01'--"]) assert.equal(mesValido(m, '2026-12-23'), '2026-12-01');
  assert.equal(sumarMeses('2026-12-01', 1), '2027-01-01');
  assert.equal(sumarMeses('2027-01-01', -1), '2026-12-01');
});
test('F8 · un costo con algo pendiente es provisional, nunca definitivo', () => {
  assert.equal(situacion({ total: 100, motivos: [] })[0], 'Definitivo');
  assert.equal(situacion({ total: 100, motivos: ['Mes sin cerrar'] })[0], 'Provisional');
  assert.equal(situacion({ total: 0, motivos: [] })[0], 'Sin costo');
});
test('F8 · lo que ningún lote recibió se informa aparte', () => {
  const m = { cargos: [{ pendiente: true, monto_bs: 50 }, { pendiente: false, monto_bs: 900 }], lineas: [{ sin_lote: 20 }, { sin_lote: 0 }] } as unknown as Mes;
  assert.deepEqual(porAsignar(m), { comunes: 50, sinLote: 20 });
});
test('F8 · uso del presupuesto: comprometido más ejecutado; sin presupuesto no hay porcentaje', () => {
  assert.equal(uso({ presupuesto: 1000, comprometido: 400, ejecutado: 700 }), 110);
  assert.equal(uso({ presupuesto: null, comprometido: 400, ejecutado: 0 }), null);
});
test('F8 · partes de un gasto común: ignora las vacías y marca como inválida la que no es un número', () => {
  assert.deepEqual(leerPartes([['parte_a', '1.250,50'], ['parte_b', ' '], ['base', 'Toneladas'], ['parte_c', 'x']]), [{ linea_id: 'a', monto: 1250.5 }, { linea_id: 'c', monto: -1 }]);
});
