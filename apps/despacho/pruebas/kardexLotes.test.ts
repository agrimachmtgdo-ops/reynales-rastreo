import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularKardex, cantidadSinSigno, ingresosEgresos, esAjuste, esCorreccion, leerFiltrosKardex, resumenPorLote, type MovimientoKardex } from '../src/lib/kardexLotes.ts';

const lote = (codigo: string) => ({ codigo, presentacion: 'saco_50', clase: 'terminado', producto_id: 'p', producto: { nombre: 'Soya en grano C-2' } });
let n = 0;
const mov = (lote_id: string, tipo: string, kg: number, creado_en: string, extra: Partial<MovimientoKardex> = {}): MovimientoKardex => ({
  id: `m${++n}`, lote_id, tipo, motivo_tipo: null, unidades: kg / 50, kg, motivo: null, creado_en, registrado_por: 'u1',
  usuario: { nombre: 'Edwin' }, lote: lote(lote_id === 'a' ? 'SG-0112-01' : 'SG-261205-01'), asignacion: null, evento: null, ...extra,
});
// Lote A: caso real SG-0112-01 C-2.
const movs = [
  mov('a', 'inventario_inicial', 45450, '2026-12-02T13:39:00Z'),
  mov('a', 'carga', -20300, '2026-12-03T15:00:00Z'),
  mov('a', 'ajuste', 37200, '2026-12-04T17:13:00Z', { motivo_tipo: 'otro', motivo: 'Erro al actualizar los datos del kardex' }),
  mov('a', 'ajuste', -25150, '2026-12-04T17:15:00Z', { motivo_tipo: 'otro', motivo: 'Erro al actualizar los datos del kardex' }),
  mov('a', 'carga', -20300, '2026-12-05T14:00:00Z'),
  mov('a', 'ajuste', 28400, '2026-12-05T16:42:00Z', { motivo_tipo: 'conteo', motivo: 'MAL LLENADO' }),
  mov('a', 'ajuste', -20300, '2026-12-05T16:52:00Z', { motivo_tipo: 'conteo', motivo: 'MAL LLENADO' }),
  mov('b', 'produccion', 6150, '2026-12-05T19:16:00Z'),
  mov('b', 'carga', -8700 + 2850, '2026-12-05T20:35:00Z'),
];

test('saldo del lote después de cada movimiento, más reciente primero', () => {
  const f = leerFiltrosKardex({ desde: '2026-12-05', hasta: '2026-12-05' }, '2026-12-05');
  const { filas, totales } = calcularKardex(movs, f);
  assert.equal(filas.length, 5);
  assert.equal(filas[0]!.m.lote_id, 'b');
  const ultimoA = filas.find((x) => x.m.lote_id === 'a')!;
  assert.equal(ultimoA.saldoKg, 25000);
  assert.equal(ultimoA.saldoUnidades, 500);
  assert.equal(ultimoA.dobleDescuento, true, 'el −20.300 repite una carga');
  assert.equal(filas.find((x) => x.m.kg === 28400)!.dobleDescuento, false);
  assert.equal(totales.ajustes, 2);
  assert.equal(totales.ajustesError, 2, 'MAL LLENADO corrige un error');
  assert.equal(totales.saldoCierreKg, 25000 + 300);
  assert.equal(totales.lotesConSaldo, 2);
});

test('filtros: solo ajustes y período anterior fuera de la tabla pero dentro del saldo', () => {
  const f = leerFiltrosKardex({ desde: '2026-12-04', hasta: '2026-12-05', ajustes: '1' }, '2026-12-05');
  const { filas, totales } = calcularKardex(movs, f);
  assert.equal(filas.length, 4);
  assert.ok(filas.every((x) => x.m.tipo === 'ajuste'));
  assert.equal(totales.ajustesMasKg, 65600);
  assert.equal(totales.ajustesMenosKg, 45450);
});

test('resumen por lote cuadra: inicial + entradas − salidas + ajustes = final', () => {
  const f = leerFiltrosKardex({ desde: '2026-12-04', hasta: '2026-12-05' }, '2026-12-05');
  for (const x of resumenPorLote(movs, f)) {
    assert.equal(Math.round((x.inicialKg + x.entradasKg - x.salidasKg + x.ajustesKg) * 10) / 10, x.finalKg, x.codigo);
  }
  const a = resumenPorLote(movs, f).find((x) => x.lote_id === 'a')!;
  assert.equal(a.inicialKg, 25150);
  assert.equal(a.finalKg, 25000);
});

test('día de La Paz: un movimiento a las 23:30 del 04/12 (03:30 UTC del 05) cuenta el 04', () => {
  const m = [mov('c', 'produccion', 500, '2026-12-05T03:30:00Z')];
  assert.equal(calcularKardex(m, leerFiltrosKardex({ desde: '2026-12-04', hasta: '2026-12-04' }, '2026-12-05')).filas.length, 1);
  assert.equal(calcularKardex(m, leerFiltrosKardex({ desde: '2026-12-05', hasta: '2026-12-05' }, '2026-12-05')).filas.length, 0);
});

test('correcciones y filtros por defecto', () => {
  assert.equal(esCorreccion({ tipo: 'ajuste', motivo_tipo: 'merma', motivo: 'Sacos rotos en la nave' }), false);
  assert.equal(esCorreccion({ tipo: 'ajuste', motivo_tipo: 'conteo', motivo: 'Error al registrar' }), true);
  const f = leerFiltrosKardex({}, '2026-12-05');
  assert.equal(f.desde, '2026-11-29');
  assert.equal(f.clase, 'terminado');
  assert.equal(leerFiltrosKardex({ lote: "sg-01' or 1=1" }, '2026-12-05').lote, 'SG-01OR11');
});

test('L1: una corrección cuenta como ajuste que corrige un error', () => {
  assert.equal(esAjuste('correccion'), true);
  assert.equal(esAjuste('carga'), false);
  assert.equal(esCorreccion({ tipo: 'correccion', motivo_tipo: null, motivo: 'Se registró dos veces' }), true);
});

test('ingresos y egresos en columnas separadas', () => {
  const movs = [mov('a', 'produccion', 2850, '2026-12-05T21:00:00Z'), mov('a', 'carga', -20300, '2026-12-05T22:00:00Z'), mov('a', 'ajuste', -12550, '2026-12-05T23:00:00Z')];
  assert.deepEqual(ingresosEgresos(movs), { ingresoKg: 2850, egresoKg: 32850 });
  assert.equal(cantidadSinSigno({ ...movs[1]!, lote: lote('SG-0112-01') } as MovimientoKardex), '406 sacos');
});
