import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  ajustesNetoKg, consultaResumen, etiquetaCalibre, ingresosKg, leerFiltrosResumen, numResumen, rangoPeriodo, resumenPorProducto, salidaNetaKg,
  sonAjustesAltos, type MovResumen, type ProductoResumen,
} from '../src/lib/resumenProductoLotes.ts';

const productos: ProductoResumen[] = [
  { id: 'sg', nombre: 'Soya en grano', base: null },
  { id: 'c1', nombre: 'Soya en grano C-1', base: 'sg' },
  { id: 'c2', nombre: 'Soya en grano C-2', base: 'sg' },
  { id: 'hi', nombre: 'Harina Integral', base: null },
];
const mov = (lote_id: string, producto_id: string, tipo: string, kg: number, creado_en: string, presentacion = 'saco_50'): MovResumen => ({
  lote_id, tipo, kg, unidades: presentacion === 'granel' ? null : kg / 50, creado_en, lote: { producto_id, presentacion },
});

const movs: MovResumen[] = [
  // Antes del período: saldo inicial de C-1 = 10.000 kg.
  mov('a', 'c1', 'produccion', 10000, '2026-11-28T15:00:00Z'),
  // En el período (diciembre).
  mov('a', 'c1', 'carga', -6000, '2026-12-03T15:00:00Z'),
  mov('a', 'c1', 'devolucion', 1000, '2026-12-03T16:00:00Z'),
  mov('b', 'c2', 'inventario_inicial', 45450, '2026-12-02T13:39:00Z'),
  mov('b', 'c2', 'ajuste', 37200, '2026-12-04T17:13:00Z'),
  mov('b', 'c2', 'ajuste', -25150, '2026-12-04T17:15:00Z'),
  mov('b', 'c2', 'carga', -20300, '2026-12-05T14:00:00Z'),
  mov('c', 'sg', 'produccion', 30000, '2026-12-06T14:00:00Z'),
  mov('c', 'sg', 'carga', -30000, '2026-12-07T14:00:00Z'),
  mov('h', 'hi', 'inventario_inicial', 232000, '2026-12-02T13:00:00Z'),
  mov('h', 'hi', 'carga', -297250, '2026-12-04T13:00:00Z'),
  mov('h', 'hi', 'devolucion', 65250, '2026-12-05T13:00:00Z'),
  // Después del período: no cuenta.
  mov('a', 'c1', 'carga', -2000, '2026-12-11T15:00:00Z'),
];
const f = { desde: '2026-12-01', hasta: '2026-12-10' };

test('separa saldo inicial, ingresos, ajustes y salida neta (cargado − devuelto) y cuadra', () => {
  const r = resumenPorProducto(movs, productos, f);
  const soya = r.grupos.find((g) => g.id === 'sg')!;
  const c1 = soya.filas.find((x) => x.producto_id === 'c1')!;
  assert.equal(c1.inicialKg, 10000);
  assert.equal(c1.cargadoKg, 6000);
  assert.equal(c1.corregidoKg, 1000);
  assert.equal(salidaNetaKg(c1), 5000);
  assert.equal(c1.finalKg, 5000);
  assert.equal(c1.finalUnidades, 100);
  assert.equal(c1.etiqueta, 'C-1');
  const c2 = soya.filas.find((x) => x.producto_id === 'c2')!;
  assert.equal(ajustesNetoKg(c2), 12050);
  assert.equal(c2.ajustes, 2);
  assert.equal(c2.finalKg, 45450 + 12050 - 20300);
  // Cuadra: inicial + ingresos ± ajustes − salida neta − otras = final.
  for (const x of [...r.grupos, ...r.grupos.flatMap((g) => g.filas), r.total]) {
    assert.equal(Math.round(x.inicialKg + ingresosKg(x) + ajustesNetoKg(x) - salidaNetaKg(x) - x.otrasSalidasKg), Math.round(x.finalKg));
  }
});

test('el producto base con variantes aparece como «Sin calibre» y al final', () => {
  const soya = resumenPorProducto(movs, productos, f).grupos.find((g) => g.id === 'sg')!;
  assert.deepEqual(soya.filas.map((x) => x.etiqueta), ['C-1', 'C-2', 'Sin calibre']);
  assert.equal(soya.produccionKg, 30000);
  assert.equal(soya.inicialKg, 10000);
});

test('un producto sin variantes no repite su fila y el total suma todo', () => {
  const r = resumenPorProducto(movs, productos, f);
  const harina = r.grupos.find((g) => g.id === 'hi')!;
  assert.equal(harina.filas.length, 0);
  assert.equal(salidaNetaKg(harina), 232000);
  assert.equal(harina.finalKg, 0);
  assert.equal(r.total.inventarioInicialKg, 277450);
  assert.equal(r.hayOtrasSalidas, false);
});

test('compara con el saldo actual de los lotes y marca la diferencia', () => {
  const saldos = new Map([['c1', 5000], ['c2', 37200], ['hi', 0], ['sg', 0]]);
  const r = resumenPorProducto(movs, productos, f, saldos);
  const soya = r.grupos.find((g) => g.id === 'sg')!;
  assert.equal(soya.filas.find((x) => x.producto_id === 'c1')!.diferenciaKg, 0);
  assert.equal(soya.filas.find((x) => x.producto_id === 'c2')!.diferenciaKg, 37200 - 37200 + 0);
  const mal = resumenPorProducto(movs, productos, f, new Map([['c1', 4900]]));
  assert.equal(mal.grupos.find((g) => g.id === 'sg')!.filas.find((x) => x.producto_id === 'c1')!.diferenciaKg, 100);
});

test('otras salidas (consumo) y otros ingresos (recepción) van en sus columnas', () => {
  const r = resumenPorProducto([
    mov('s', 'hi', 'recepcion', 5000, '2026-12-02T10:00:00Z', 'granel'),
    mov('s', 'hi', 'consumo', -1200, '2026-12-03T10:00:00Z', 'granel'),
  ], productos, f);
  const g = r.grupos[0];
  assert.equal(g.otrosIngresosKg, 5000);
  assert.equal(g.otrasSalidasKg, 1200);
  assert.equal(g.finalKg, 3800);
  assert.equal(g.finalUnidades, 0);
  assert.equal(g.granel, true);
  assert.ok(r.hayOtrosIngresos && r.hayOtrasSalidas);
});

test('ajustes altos: más de 1.000 kg y más del 10 % de lo que había o entró', () => {
  const soya = resumenPorProducto(movs, productos, f).grupos.find((g) => g.id === 'sg')!;
  assert.equal(soya.filas.find((x) => x.producto_id === 'c2')!.ajustesAltos, true);
  assert.equal(soya.filas.find((x) => x.producto_id === 'c1')!.ajustesAltos, false);
  assert.equal(sonAjustesAltos({ ...soya, ajustesMasKg: 900, ajustesMenosKg: 0 }), false);
});

test('períodos rápidos y lectura de la URL', () => {
  assert.deepEqual(rangoPeriodo('semana', '2026-12-10'), { desde: '2026-12-07', hasta: '2026-12-10' }); // jueves → lunes 7
  assert.deepEqual(rangoPeriodo('semana', '2026-12-13'), { desde: '2026-12-07', hasta: '2026-12-13' }); // domingo
  assert.deepEqual(rangoPeriodo('mes_anterior', '2026-12-10'), { desde: '2026-11-01', hasta: '2026-11-30' });
  assert.deepEqual(rangoPeriodo('mes_anterior', '2027-01-05'), { desde: '2026-12-01', hasta: '2026-12-31' });
  const d = leerFiltrosResumen({}, '2026-12-10');
  assert.deepEqual(d, { periodo: 'mes', desde: '2026-12-01', hasta: '2026-12-10', clase: 'terminado', vista: 'calibre' });
  const r = leerFiltrosResumen({ periodo: 'rango', desde: '2026-12-09', hasta: '2026-12-02', clase: 'subproducto', vista: 'producto' }, '2026-12-10');
  assert.deepEqual(r, { periodo: 'rango', desde: '2026-12-02', hasta: '2026-12-09', clase: 'subproducto', vista: 'producto' });
  assert.equal(consultaResumen(d), '');
  assert.equal(consultaResumen(r), 'periodo=rango&desde=2026-12-02&hasta=2026-12-09&clase=subproducto&vista=producto');
});

test('etiqueta de calibre y números con signo', () => {
  assert.equal(etiquetaCalibre('Soya en grano C-1:C-2', 'Soya en grano'), 'C-1:C-2');
  assert.equal(etiquetaCalibre('HIS-EXT', 'Soya en grano'), 'HIS-EXT');
  assert.equal(numResumen(-409000, true), '− 409.000');
  assert.equal(numResumen(10450, true), '+ 10.450');
  assert.equal(numResumen(0, true), '0');
});
