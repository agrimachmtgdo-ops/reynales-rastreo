import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cargasDeFormulario, cuantos, cupoLote, enKilos, existenciaDeLinea, lotesDeLinea, motivoCupo, revisarCarga, sugerirFefo, type LineaCarga, type LoteCarga } from '../src/lib/cargaLocal.ts';
import { mensajeError } from '../src/lib/errores.ts';

// Datos ficticios.
const L1 = '11111111-1111-1111-1111-111111111111';
const L2 = '22222222-2222-2222-2222-222222222222';
const id = (n: number) => `aaaaaaaa-0000-0000-0000-${String(n).padStart(12, '0')}`;
const linea = (sacos: number, mas: Partial<LineaCarga> = {}): LineaCarga => ({ linea_id: L1, producto_id: 'harina', producto: 'Producto A', presentacion: 'saco_50', sacos, ...mas });
const lote = (n: number, sacos: number, mas: Partial<LoteCarga> = {}): LoteCarga => ({ id: id(n), codigo: `LOTE-${n}`, producto_id: 'harina', presentacion: 'saco_50', nota_id: 'n', vence: null, impedimento: null,
  saldo_unidades: sacos, saldo_kg: sacos * 50, retenido_kg: 0, reservado_kg: 0, cupo: sacos, ...mas });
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
  assert.equal(r.lineas[L1]!.falta, 131);
  assert.deepEqual(existenciaDeLinea(linea(460), [linea(460)], lotes), { disponible: 329, faltante: 131 });
});

test('Carga local · más de lo que queda en el lote avisa aunque la suma coincida', () => {
  const r = revisarCarga([linea(100)], { [L1]: [fila(1, '80'), fila(2, '20')] }, [lote(1, 75), lote(2, 50)]);
  assert.equal(r.completa, false);
  assert.deepEqual(r.lineas[L1]!.avisos, ['Del lote LOTE-1 solo hay 75 sacos para esta nota.', null]);
});

test('Carga local · si los kilos no alcanzan para los sacos del lote, manda el menor y lo explica', () => {
  const corto = lote(1, 75, { saldo_kg: 3740, cupo: 74 });
  assert.match(motivoCupo(corto), /^figura con 75 sacos, pero sus 3[.,]?740 kg no alcanzan$/);
  assert.equal(revisarCarga([linea(74)], { [L1]: [fila(1, '74')] }, [corto]).completa, true);
  assert.equal(revisarCarga([linea(75)], { [L1]: [fila(1, '75')] }, [corto]).completa, false);
});

test('Carga local · un lote sin liberación válida no se carga; lo retenido o reservado se descuenta y se explica', () => {
  for (const impedimento of ['Retenido', 'Rechazado', 'En reproceso', 'En análisis', 'Vencido']) {
    const x = lote(1, 100, { impedimento, cupo: 0 });
    assert.equal(cupoLote(x), 0);
    const r = revisarCarga([linea(10)], { [L1]: [fila(1, '10')] }, [x]);
    assert.deepEqual([r.completa, r.lineas[L1]!.avisos[0]], [false, `El lote LOTE-1 no se puede cargar: ${impedimento.toLowerCase()}.`]);
  }
  const parte = lote(2, 100, { cupo: 60, reservado_kg: 1500, retenido_kg: 500 });
  assert.equal(motivoCupo(parte), '10 sacos en retención de Calidad · 30 sacos en reserva para otra venta');
  assert.equal(revisarCarga([linea(61)], { [L1]: [fila(2, '61')] }, [parte]).completa, false);
  assert.equal(motivoCupo(lote(3, 5)), '');
});

test('Carga local · FEFO: 460 sacos en seis lotes, primero el que vence antes', () => {
  const lotes = [lote(3, 60, { vence: '2030-03-01' }), lote(1, 100, { vence: '2030-01-01' }), lote(6, 200), lote(2, 75, { vence: '2030-02-01' }),
    lote(9, 500, { vence: '2029-12-01', impedimento: 'Retenido', cupo: 0 }), lote(5, 95, { vence: '2030-05-01' }), lote(4, 50, { vence: '2030-04-01' })];
  const s = sugerirFefo([linea(460)], lotes);
  assert.deepEqual(s[L1], [fila(1, '100'), fila(2, '75'), fila(3, '60'), fila(4, '50'), fila(5, '95'), fila(6, '80')]);
  assert.equal(revisarCarga([linea(460)], s, lotes).completa, true);
});

test('Carga local · FEFO sin existencia suficiente reparte lo que hay y deja el faltante', () => {
  const lotes = [lote(1, 100, { vence: '2030-01-01' }), lote(2, 229, { vence: '2030-02-01' })];
  const s = sugerirFefo([linea(460)], lotes);
  const r = revisarCarga([linea(460)], s, lotes);
  assert.deepEqual([r.completa, r.lineas[L1]!.total, r.lineas[L1]!.falta], [false, 329, 131]);
  assert.deepEqual(sugerirFefo([linea(10)], [])[L1], []);
});

test('Carga local · FEFO con dos líneas del mismo producto no reparte dos veces el mismo saco', () => {
  const lineas = [linea(40), linea(40, { linea_id: L2 })];
  const lotes = [lote(1, 50, { vence: '2030-01-01' }), lote(2, 30, { vence: '2030-02-01' })];
  const s = sugerirFefo(lineas, lotes);
  assert.deepEqual(s, { [L1]: [fila(1, '40')], [L2]: [fila(1, '10'), fila(2, '30')] });
  assert.equal(revisarCarga(lineas, s, lotes).completa, true);
  assert.equal(existenciaDeLinea(lineas[0]!, lineas, [lote(1, 50)]).faltante, 30);
});

test('Carga local · a granel se cuentan kilos', () => {
  const g = (n: number, kg: number) => lote(n, 0, { presentacion: 'granel', saldo_unidades: null, saldo_kg: kg, cupo: Math.floor(kg) });
  const l = linea(2500, { presentacion: 'granel' });
  assert.equal(revisarCarga([l], { [L1]: [fila(1, '2.000'), fila(2, '500')] }, [g(1, 2000.5), g(2, 800)]).completa, true);
  const r = revisarCarga([l], { [L1]: [fila(1, '2000')] }, [g(1, 1500), g(2, 800)]);
  assert.match(r.lineas[L1]!.avisos[0]!, /solo hay 1[.,]?500 kg/);
  assert.equal(r.lineas[L1]!.falta, 500);
  assert.equal(enKilos(500, 'granel'), '');
});

test('Carga local · el mismo lote no se repite en un producto y suma contra su saldo en otra línea igual', () => {
  const r = revisarCarga([linea(80)], { [L1]: [fila(1, '40'), fila(1, '40')] }, [lote(1, 100)]);
  assert.equal(r.completa, false);
  assert.match(r.lineas[L1]!.avisos[1]!, /ya está en otra fila/);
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

test('Carga local · cantidades y kilos en palabras; de más tampoco se registra', () => {
  assert.equal(cuantos(1, 'saco_50'), '1 saco');
  assert.match(enKilos(460, 'saco_50'), /^23[.,]?000 kg$/);
  assert.match(enKilos(3, 'big_bag_1200'), /^3[.,]?600 kg$/);
  const r = revisarCarga([linea(10)], { [L1]: [fila(1, '15')] }, [lote(1, 100)]);
  assert.deepEqual([r.completa, r.lineas[L1]!.falta], [false, -5]);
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

test('Carga local · lo sugerido no se envía sin la confirmación de Almacén', () => {
  const con = (m: Record<string, string[]>) => cargasDeFormulario([L1], (c) => ({ [`lote_${L1}`]: [id(1)], [`sacos_${L1}`]: ['5'], ...m })[c] ?? []).ok;
  assert.equal(con({ sugerida: ['si'] }), false);
  assert.equal(con({ sugerida: ['si'], confirmada: ['si'] }), true);
  assert.equal(con({ sugerida: ['no'] }), true);
});

test('Carga local · los rechazos de la base llegan completos a la pantalla', () => {
  for (const m of ['Del lote LOTE-1 hay 70 sacos disponibles para esta nota (30 sacos reservados para otra venta).', 'El lote LOTE-1 no tiene liberación válida (en análisis): no se carga.',
    'La nota NV-000 ya fue cargada: no se descuenta otra vez.', 'Hay un lote repetido en el mismo producto: junte su cantidad en una sola fila.']) assert.equal(mensajeError({ code: 'P0001', message: m }), m);
});
