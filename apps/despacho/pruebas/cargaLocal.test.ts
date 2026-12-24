import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cargasDeFormulario, cupoLote, lotesDeLinea, revisarCarga, textoFalta, type LineaCarga, type LoteCarga } from '../src/lib/cargaLocal.ts';

// Datos ficticios.
const L1 = '11111111-1111-1111-1111-111111111111';
const L2 = '22222222-2222-2222-2222-222222222222';
const id = (n: number) => `aaaaaaaa-0000-0000-0000-${String(n).padStart(12, '0')}`;
const linea = (sacos: number, mas: Partial<LineaCarga> = {}): LineaCarga => ({ linea_id: L1, producto_id: 'harina', producto: 'Producto A', presentacion: 'saco_50', sacos, ...mas });
const lote = (n: number, sacos: number, mas: Partial<LoteCarga> = {}): LoteCarga => ({ id: id(n), codigo: `LOTE-${n}`, producto_id: 'harina', presentacion: 'saco_50', saldo_unidades: sacos, saldo_kg: sacos * 50, ...mas });
const fila = (n: number, cantidad: string) => ({ lote: id(n), cantidad });

test('Carga local · una nota se completa con cuatro lotes', () => {
  const lotes = [lote(1, 100), lote(2, 150), lote(3, 60), lote(4, 200)];
  const r = revisarCarga([linea(460)], { [L1]: [fila(1, '100'), fila(2, '150'), fila(3, '60'), fila(4, '150')] }, lotes);
  assert.equal(r.completa, true);
  assert.deepEqual(r.lineas[L1], { total: 460, falta: 0, avisos: [null, null, null, null] });
});

test('Carga local · con menos sacos que la nota no se puede registrar y dice cuántos faltan', () => {
  const lotes = [lote(1, 1), lote(2, 100), lote(3, 100), lote(4, 128)];
  const r = revisarCarga([linea(460)], { [L1]: [fila(1, '1'), fila(2, '100'), fila(3, '100'), fila(4, '128')] }, lotes);
  assert.equal(r.completa, false);
  assert.equal(textoFalta(r.lineas[L1]!.falta, 'saco_50'), 'Faltan 131 sacos');
});

test('Carga local · más de lo que queda en el lote avisa aunque la suma coincida', () => {
  const r = revisarCarga([linea(100)], { [L1]: [fila(1, '80'), fila(2, '20')] }, [lote(1, 75), lote(2, 50)]);
  assert.equal(r.completa, false);
  assert.deepEqual(r.lineas[L1]!.avisos, ['Del lote LOTE-1 solo quedan 75 sacos.', null]);
});

test('Carga local · si los kilos no alcanzan para los sacos del lote, manda el menor y lo explica', () => {
  const corto = lote(1, 75, { saldo_kg: 3740 });
  assert.deepEqual(cupoLote(corto), { cupo: 74, porKilos: true });
  assert.equal(revisarCarga([linea(74)], { [L1]: [fila(1, '74')] }, [corto]).completa, true);
  const r = revisarCarga([linea(75)], { [L1]: [fila(1, '75')] }, [corto]);
  assert.equal(r.completa, false);
  assert.match(r.lineas[L1]!.avisos[0]!, /^El lote LOTE-1 figura con 75 sacos, pero sus 3[.,]?740 kg alcanzan para 74\.$/);
  assert.equal(cupoLote(lote(2, 0, { saldo_kg: 10 })).cupo, 0);
  assert.equal(cupoLote(lote(3, 10, { presentacion: 'saco_40', saldo_kg: 400 })).cupo, 10);
  assert.equal(cupoLote(lote(4, 3, { presentacion: 'big_bag_1200', saldo_kg: 3600 })).cupo, 3);
});

test('Carga local · a granel se cuentan kilos', () => {
  const g = (n: number, kg: number) => lote(n, 0, { presentacion: 'granel', saldo_unidades: null, saldo_kg: kg });
  const l = linea(2500, { presentacion: 'granel' });
  assert.equal(revisarCarga([l], { [L1]: [fila(1, '2.000'), fila(2, '500')] }, [g(1, 2000.5), g(2, 800)]).completa, true);
  const r = revisarCarga([l], { [L1]: [fila(1, '2000')] }, [g(1, 1500), g(2, 800)]);
  assert.match(r.lineas[L1]!.avisos[0]!, /solo quedan 1[.,]?500 kg/);
  assert.equal(textoFalta(r.lineas[L1]!.falta, 'granel'), 'Faltan 500 kg');
});

test('Carga local · el mismo lote suma contra su saldo, en una fila repetida o en otra línea igual', () => {
  const r = revisarCarga([linea(80)], { [L1]: [fila(1, '40'), fila(1, '40')] }, [lote(1, 75)]);
  assert.deepEqual([r.completa, r.lineas[L1]!.avisos[0], Boolean(r.lineas[L1]!.avisos[1])], [false, null, true]);
  const dos = revisarCarga([linea(40), linea(40, { linea_id: L2 })], { [L1]: [fila(1, '40')], [L2]: [fila(1, '40')] }, [lote(1, 75)]);
  assert.deepEqual([dos.completa, Boolean(dos.lineas[L2]!.avisos[0])], [false, true]);
});

test('Carga local · fila vacía no estorba; cantidad sin lote, con decimales o en cero avisa', () => {
  const lotes = [lote(1, 100), lote(2, 100)];
  assert.equal(revisarCarga([linea(10)], { [L1]: [fila(1, ''), fila(2, '10'), { lote: '', cantidad: '' }] }, lotes).completa, true);
  for (const f of [{ lote: '', cantidad: '10' }, fila(1, '9,5'), fila(1, '0'), fila(1, '-3')]) {
    const r = revisarCarga([linea(10)], { [L1]: [f] }, lotes);
    assert.equal(r.completa, false);
    assert.ok(r.lineas[L1]!.avisos[0]);
  }
});

test('Carga local · todos los productos deben estar completos; otro producto o presentación no se ofrece', () => {
  const lotes = [lote(1, 100), lote(2, 100, { producto_id: 'soya' }), lote(3, 100, { presentacion: 'saco_40' })];
  assert.deepEqual(lotesDeLinea(linea(10), lotes).map((x) => x.codigo), ['LOTE-1']);
  const lineas = [linea(10), linea(20, { linea_id: L2, producto_id: 'soya' })];
  assert.equal(revisarCarga(lineas, { [L1]: [fila(1, '10')] }, lotes).completa, false);
  assert.equal(revisarCarga(lineas, { [L1]: [fila(1, '10')], [L2]: [fila(2, '20')] }, lotes).completa, true);
  assert.equal(revisarCarga([], {}, []).completa, false);
});

test('Carga local · textos del total', () => {
  assert.equal(textoFalta(0, 'saco_50'), 'Completo');
  assert.equal(textoFalta(1, 'saco_50'), 'Falta 1 saco');
  assert.equal(textoFalta(-5, 'saco_50'), 'Sobran 5 sacos');
});

test('Carga local · el formulario envía todas las filas en orden y salta las vacías', () => {
  const campos: Record<string, string[]> = { [`lote_${L1}`]: [id(1), id(2), '', id(4)], [`sacos_${L1}`]: ['100', '', '', '1.360'], [`lote_${L2}`]: [id(5)], [`sacos_${L2}`]: ['7'] };
  const r = cargasDeFormulario([L1, L2, 'no-es-uuid'], (c) => campos[c] ?? []);
  assert.deepEqual(r, { ok: true, cargas: [{ linea_id: L1, lote_id: id(1), sacos: 100 }, { linea_id: L1, lote_id: id(4), sacos: 1360 }, { linea_id: L2, lote_id: id(5), sacos: 7 }] });
});

test('Carga local · el formulario rechaza cantidad sin lote, no entera o nada escrito', () => {
  const enviar = (lotes: string[], sacos: string[]) => cargasDeFormulario([L1], (c) => (c.startsWith('lote_') ? lotes : sacos)).ok;
  assert.equal(enviar([''], ['5']), false);
  assert.equal(enviar([id(1)], ['5,5']), false);
  assert.equal(enviar([id(1)], ['']), false);
});
