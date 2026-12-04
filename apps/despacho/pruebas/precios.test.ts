import { test } from 'node:test';
import assert from 'node:assert/strict';
import { celdaPrecio, columnasIncoterm, margen, sumarDias, type PrecioRef } from '../src/lib/precios.ts';

const P = (x: Partial<PrecioRef>): PrecioRef => ({
  id: 'x', producto_id: 'a', incoterm: 'FCA', precio_lista: 520, precio_piso: 505, vigente_desde: '2026-12-01', vigente_hasta: null,
  nota: null, creado_en: '2026-12-01T10:00:00Z', creado_por: null, ...x,
});
const HOY = '2026-12-04';

test('sin precios la celda queda «sin»', () => {
  assert.equal(celdaPrecio([], HOY).estado, 'sin');
});

test('precio abierto es vigente; el historial va del más nuevo al más antiguo', () => {
  const c = celdaPrecio([P({ id: 'v', vigente_desde: '2026-11-01', vigente_hasta: '2026-11-30' }), P({ id: 'n' })], HOY);
  assert.equal(c.estado, 'vigente');
  assert.equal(c.precio?.id, 'n');
  assert.deepEqual(c.historial.map((p) => p.id), ['n', 'v']);
});

test('vence dentro de 15 días se avisa, salvo que ya haya uno cargado para después', () => {
  const vence = P({ id: 'v', vigente_hasta: '2026-12-15' });
  assert.equal(celdaPrecio([vence], HOY).estado, 'vence');
  assert.equal(celdaPrecio([vence, P({ id: 's', vigente_desde: '2026-12-16' })], HOY).estado, 'vigente');
  assert.equal(celdaPrecio([P({ vigente_hasta: '2026-12-31' })], HOY).estado, 'vigente');
});

test('sin vigente pero con uno futuro, la celda es «proximo»', () => {
  const c = celdaPrecio([P({ id: 'f', vigente_desde: '2026-12-10' }), P({ id: 'g', vigente_desde: '2027-01-01' })], HOY);
  assert.equal(c.estado, 'proximo');
  assert.equal(c.precio?.id, 'f');
});

test('columnas: FCA, CPT y FOB siempre; otros solo si tienen precio, en orden de Incoterms', () => {
  assert.deepEqual(columnasIncoterm([]), ['FCA', 'CPT', 'FOB']);
  assert.deepEqual(columnasIncoterm([P({ incoterm: 'DAP' }), P({ incoterm: 'EXW' })]), ['EXW', 'FCA', 'CPT', 'DAP', 'FOB']);
});

test('margen y fechas', () => {
  assert.equal(margen(P({})), 15);
  assert.equal(margen(P({ precio_piso: null })), null);
  assert.equal(sumarDias('2026-12-25', 15), '2027-01-09');
});
