import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agrupar, bandeja, cantidad, contiene, enUnidades, lotesPara, textoReserva, type Compromiso, type Existencia, type Reserva } from '../src/lib/existencias.ts';

const l = (id: string, producto_id: string, presentacion: string, r: Partial<Existencia>): Existencia => ({
  lote_id: id, codigo: id, producto_id, producto: producto_id, presentacion, kg_unidad: 50, nave: null, vence: null, impedimento: null,
  fisico_kg: 0, retenido_kg: 0, reservado_kg: 0, disponible_kg: 0, en_carga_kg: 0, sin_respaldo_kg: 0, ...r,
});

test('cantidad en sacos, big bags o kg', () => {
  assert.equal(cantidad('saco_50', 5000), '100 sacos');
  assert.equal(cantidad('saco_50', 50), '1 saco');
  assert.equal(cantidad('big_bag_1200', 2400), '2 big bags');
  assert.equal(cantidad('granel', 8000.5), '8.000,5 kg');
  assert.equal(cantidad(null, 120), '120 kg');
  assert.equal(enUnidades('saco_50', 1499), 29);
});

test('agrupa por producto y presentación, y el físico es la suma de los demás estados', () => {
  const g = agrupar([l('a', 'h', 'saco_50', { fisico_kg: 5000, retenido_kg: 1000, disponible_kg: 4000 }), l('b', 'h', 'saco_50', { fisico_kg: 2000, reservado_kg: 1500, en_carga_kg: 500 }), l('c', 'h', 'granel', { fisico_kg: 10, disponible_kg: 10 })]);
  assert.equal(g.length, 2);
  const t = g[0]!.total;
  assert.equal(t.fisico_kg, t.retenido_kg + t.reservado_kg + t.disponible_kg + t.en_carga_kg);
  assert.equal(t.fisico_kg, 7000);
});

test('para una venta solo se ofrecen lotes de su producto o variante, su presentación y con saldo disponible', () => {
  const filas = [l('a', 'h', 'saco_50', { disponible_kg: 50 }), l('b', 'h', 'saco_40', { disponible_kg: 40 }), l('c', 'h1', 'saco_50', { disponible_kg: 50 }), l('d', 'x', 'saco_50', { disponible_kg: 50 }), l('e', 'h', 'saco_50', {})];
  const base = new Map([['h', null], ['h1', 'h'], ['x', null]]);
  assert.deepEqual(lotesPara({ producto_id: 'h', presentacion: 'saco_50' }, filas, base).map((x) => x.lote_id), ['a', 'c']);
  assert.deepEqual(lotesPara({ producto_id: 'h1', presentacion: null }, filas, base).map((x) => x.lote_id), ['c']);
  assert.deepEqual(lotesPara({ producto_id: null, presentacion: null }, filas, base), []);
});

test('el aviso de reserva dice qué se reservó y cuánto falta', () => {
  assert.equal(textoReserva({ presentacion: 'saco_50', reservado_kg: 1500, faltante_kg: 2000, lotes: [{ lote: 'HI-1' }] }), 'Se reservaron 30 sacos de HI-1. Faltan 40 sacos.');
  assert.equal(textoReserva({ presentacion: 'saco_50', reservado_kg: 0, faltante_kg: 500, lotes: [] }), 'No hay producto liberado disponible. Faltan 10 sacos.');
});

test('búsqueda sin acentos', () => {
  assert.ok(contiene('avicola', 'Avícola del Sur'));
  assert.ok(contiene('', null));
  assert.ok(!contiene('torta', 'Harina', null));
});

const c = (r: Partial<Compromiso>): Compromiso => ({
  tipo: 'pedido', id: 'p1', linea_id: null, venta: 'PED-1', cliente: 'A', producto_id: 'h', producto: 'Harina', presentacion: 'saco_50', fecha: '2026-12-24', prioridad: 'normal',
  tope_kg: 5000, cargado_kg: 0, reservado_kg: 0, por_reservar_kg: 5000, disponible_kg: 0, faltante_kg: 0, retenido_kg: 0, puede: true, por_liberar_kg: 0, por_producir_kg: 0, de_otros_kg: 0, ...r,
});
const res = (r: Partial<Reserva>): Reserva => ({
  id: 'r1', numero: 1, venta: 'PED-1', cliente: 'A', pedido_id: 'p1', nota_id: null, envio: null, planta: null, lote_id: 'l', lote: 'HI-1', producto: 'Harina', presentacion: 'saco_50', kg: 500, consumido_kg: 0, liberado_kg: 0,
  pendiente_kg: 500, estado: 'activa', motivo: null, sin_respaldo: false, registro: null, registrado_en: '', puede: true, fecha: '2026-12-24', lote_vencido: false, venta_cerrada: false, ...r,
});
const casos = (x: Compromiso[], y: Reserva[] = []) => bandeja(x, y, '2026-12-22').map((f) => f.caso);

test('bandeja: cada venta aparece en los casos que le corresponden', () => {
  assert.deepEqual(casos([c({})]), ['sin_reserva']);
  assert.deepEqual(casos([c({ reservado_kg: 1000, por_reservar_kg: 4000 })]), ['parcial']);
  assert.deepEqual(casos([c({ reservado_kg: 5000, por_reservar_kg: 0 })]), []);
  assert.deepEqual(casos([c({ faltante_kg: 3000, por_liberar_kg: 1000, por_producir_kg: 2000, de_otros_kg: 500 })]), ['sin_reserva', 'insuficiente', 'por_liberar', 'por_producir', 'de_otros']);
});
test('bandeja: reservas vencidas y de ventas cerradas', () => {
  assert.deepEqual(casos([], [res({}), res({ id: 'r2', fecha: '2026-12-21' }), res({ id: 'r3', lote_vencido: true }), res({ id: 'r4', venta_cerrada: true, fecha: '2026-12-01' }), res({ id: 'r5', estado: 'liberada', fecha: '2026-12-01' })]), ['vencida', 'vencida', 'cerrada']);
});
