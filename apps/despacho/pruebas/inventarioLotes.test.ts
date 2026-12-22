import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agruparDestinos, agruparPorProducto, calibreDe, coincideLote, haceTexto, resumenMovimientos, textoCargaNeta, textoMovimiento, textoOrigen, textoSubtotal,
  type MovimientoInventario,
} from '../src/lib/inventarioLotes.ts';

const lote = (id: string, producto_id: string, nombre: string, saldo_unidades: number | null, saldo_kg: number, presentacion = 'saco_50') =>
  ({ id, producto_id, codigo: id, presentacion, saldo_unidades, saldo_kg, producto: { nombre } });

test('agrupa por producto en orden FEFO y suma el subtotal', () => {
  const g = agruparPorProducto([lote('a', 'c2', 'Soya en grano C-2', 229, 11450), lote('b', 'c1', 'Soya en grano C-1', 652, 32600), lote('c', 'c2', 'Soya en grano C-2', 57, 2850)]);
  assert.deepEqual(g.map((x) => x.nombre), ['Soya en grano C-2', 'Soya en grano C-1']);
  assert.equal(textoSubtotal(g[0]), 'Subtotal 2 lotes · 286 sacos · 14.300 kg');
  assert.equal(textoSubtotal(g[1]), 'Subtotal 1 lote · 652 sacos · 32.600 kg');
});

test('granel no suma unidades; presentaciones mezcladas dicen «unidades»', () => {
  const [g] = agruparPorProducto([lote('a', 'p', 'Cascarilla', null, 8000, 'granel')]);
  assert.equal(textoSubtotal(g), 'Subtotal 1 lote · 8.000 kg');
  const [m] = agruparPorProducto([lote('a', 'p', 'X', 10, 500), lote('b', 'p', 'X', 1, 1200, 'big_bag_1200')]);
  assert.equal(m.unidad, 'unidades');
});

test('origen del lote', () => {
  assert.equal(textoOrigen('inventario_inicial', null), 'Inventario inicial');
  assert.equal(textoOrigen('produccion', { fecha: '2026-12-05', turno: { nombre: 'Tarde' }, linea: { nombre: 'Línea 1' } }), 'Turno Tarde 05/12/2026 · Línea 1');
  assert.equal(textoOrigen('produccion', null), 'Registro manual');
});

test('hace cuánto', () => {
  const ahora = Date.parse('2026-12-06T12:00:00Z');
  assert.equal(haceTexto('2026-12-06T11:50:00Z', ahora), 'hace 10 min');
  assert.equal(haceTexto('2026-12-06T07:00:00Z', ahora), 'hace 5 h');
  assert.equal(haceTexto('2026-12-05T10:00:00Z', ahora), 'hace 1 día');
});

test('último movimiento y ajustes de la semana', () => {
  const ahora = Date.parse('2026-12-06T12:00:00Z');
  const m = (tipo: string, kg: number, creado_en: string, extra: Partial<MovimientoInventario> = {}): MovimientoInventario =>
    ({ lote_id: 'a', tipo, motivo_tipo: null, unidades: kg / 50, kg, creado_en, asignacion: null, ...extra });
  const r = resumenMovimientos([
    m('ajuste', -1000, '2026-12-05T10:00:00Z', { motivo_tipo: 'conteo' }),
    m('carga', -20300, '2026-12-05T15:00:00Z', { asignacion: { mision: { codigo: 'MSN-BQG7YYYN' } } }),
    m('ajuste', 500, '2026-12-04T10:00:00Z', { motivo_tipo: 'conteo' }),
    m('ajuste', 500, '2026-11-20T10:00:00Z', { motivo_tipo: 'conteo' }),
  ], ahora).get('a')!;
  assert.equal(r.ajustesSemana, 2);
  assert.equal(textoMovimiento(r.ultimo, 'saco_50'), 'Carga −406 sacos · MSN-BQG7YYYN');
  assert.equal(textoMovimiento(m('ajuste', -12550, 'x', { motivo_tipo: 'conteo' }), 'saco_50', {}, [{ id: 'conteo', nombre: 'Conteo físico' }]), 'Ajuste conteo físico −251 sacos');
  assert.equal(textoMovimiento(m('produccion', 2850, 'x'), 'saco_50'), 'Envasado +57 sacos');
});

test('carga neta: lo cargado menos lo bajado del camión en la misma misión', () => {
  const ahora = Date.parse('2026-12-10T22:00:00Z');
  const mis = (codigo: string) => ({ mision: { codigo } });
  const m = (tipo: string, kg: number, creado_en: string, codigo: string | null): MovimientoInventario =>
    ({ lote_id: 'a', tipo, motivo_tipo: null, unidades: kg / 50, kg, creado_en, asignacion: codigo ? mis(codigo) : null });
  const r = resumenMovimientos([
    m('produccion', 21900, '2026-12-09T20:00:00Z', null),
    m('carga', -8700, '2026-12-10T15:00:00Z', 'MSN-UXWU3R6E'),
    m('carga', -100, '2026-12-10T16:00:00Z', 'MSN-UXWU3R6E'),
    m('devolucion', 100, '2026-12-10T16:01:00Z', 'MSN-UXWU3R6E'),
    m('carga', -5000, '2026-12-09T22:00:00Z', 'MSN-OTRA'),
  ], ahora).get('a')!;
  assert.deepEqual(r.neta, { mision: 'MSN-UXWU3R6E', kg: -8700, unidades: -174, devoluciones: 1 });
  assert.equal(textoCargaNeta(r.neta!, 'saco_50'), 'Carga neta −174 sacos · MSN-UXWU3R6E');
  const anulada = resumenMovimientos([m('carga', -100, '2026-12-10T16:00:00Z', 'MSN-X'), m('devolucion', 100, '2026-12-10T16:01:00Z', 'MSN-X')], ahora).get('a')!;
  assert.equal(textoCargaNeta(anulada.neta!, 'saco_50'), 'Carga anulada (bajada del camión) · MSN-X');
  const sinDevolucion = resumenMovimientos([m('carga', -100, '2026-12-10T16:00:00Z', 'MSN-X')], ahora).get('a')!;
  assert.equal(sinDevolucion.neta, null);
});

test('búsqueda por número o por las cargas encontradas', () => {
  assert.ok(coincideLote('SG-0112-01', 'sg 0112', new Set()) === false);
  assert.ok(coincideLote('SG-0112-01', 'sg-0112', new Set()));
  assert.ok(coincideLote('SG-261205-02', 'Coalpe', new Set(['SG-261205-02'])));
  assert.ok(!coincideLote('SG-261205-03', 'Coalpe', new Set(['SG-261205-02'])));
  assert.ok(coincideLote('X', '', new Set()));
});

test('destinos agrupados por calibre', () => {
  const c = (producto: string, unidades: number) => ({ lote: 'SG-0112-01', producto, presentacion: 'saco_50', unidades, kg: unidades * 50, etapa: 'en_ruta', entrega: null });
  const g = agruparDestinos([c('Soya en grano C-2', 406), c('Soya en grano C-3', 300), c('Soya en grano C-2', 406)]);
  assert.equal(g.length, 2);
  assert.equal(g[0].unidades, 812);
  assert.equal(calibreDe(g[1].producto), 'C-3');
  assert.equal(calibreDe('Maní'), null);
});
