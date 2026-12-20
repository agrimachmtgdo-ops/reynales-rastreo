import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularLinea, facturaDeNota, leerYoVl, lineasDeFormulario, resumenNota, textoPago, tonoNota } from '../src/lib/ventaLocal.ts';

const P = '11111111-1111-1111-1111-111111111111';

test('VL2 · línea del diseño: lista Bs 210, precio 200, 40 sacos → 4,76 % y Bs 8.000', () => {
  assert.deepEqual(calcularLinea(210, 200, 40), { precio: 200, descuento: 4.76, importe: 8000, importeLista: 8400 });
});

test('VL2 · precio vacío toma la lista; precio mayor no cuenta como descuento', () => {
  assert.equal(calcularLinea(210, null, 10).importe, 2100);
  assert.equal(calcularLinea(210, 220, 10).descuento, 0);
});

test('VL2 · resumen: más de 5 % de descuento pide aprobación de gerencia', () => {
  const ok = resumenNota([{ lista: 210, precio: 200, sacos: 40 }], 5);
  assert.equal(ok.aprobacion, false);
  assert.equal(ok.descuento, 400);
  assert.equal(ok.sacos, 40);
  const fuera = resumenNota([{ lista: 210, precio: 199, sacos: 1 }, { lista: 100, precio: 100, sacos: 2 }], 5);
  assert.equal(fuera.mayorDescuento, 5.24);
  assert.equal(fuera.aprobacion, true);
  assert.equal(fuera.total, 399);
});

test('VL2 · líneas del formulario: ignora filas vacías, lee «1.000» como mil, exige sacos enteros', () => {
  const datos: Record<string, string> = { producto_0: P, sacos_0: '1.000', precio_0: '', producto_2: P, sacos_2: '5', precio_2: '199,50' };
  const r = lineasDeFormulario((k) => datos[k] ?? null);
  assert.deepEqual(r, { ok: true, lineas: [{ producto_id: P, sacos: 1000, precio: null }, { producto_id: P, sacos: 5, precio: 199.5 }] });
  assert.equal(lineasDeFormulario(() => null).ok, false);
  const medio = lineasDeFormulario((k) => ({ producto_0: P, sacos_0: '2,5' } as Record<string, string>)[k] ?? null);
  assert.equal(medio.ok, false);
});

test('VL2 · permisos leídos de vl_yo y textos', () => {
  assert.deepEqual(leerYoVl({ ve: true, vende: true, descuento_max: '5' }).descuento_max, 5);
  assert.equal(leerYoVl(null).ve, false);
  assert.equal(textoPago('credito', 30), 'Crédito 30 días');
  assert.equal(textoPago('contado', 0), 'Contado');
  assert.equal(tonoNota('por_aprobar'), 'espera');
  assert.equal(tonoNota('lista'), 'ok');
});

test('factura de la nota: «SIN FACTURA» escrito a mano no se imprime como número', () => {
  for (const v of [null, '', '  ', 'SIN FACTURA', 'sin factura', 'Sin', 's/f', 'S / F', 'no', 'Ninguna', '—', '-', '0']) {
    assert.equal(facturaDeNota(v), null, String(v));
  }
  assert.equal(facturaDeNota(' 001234 '), '001234');
  assert.equal(facturaDeNota('F-5587'), 'F-5587');
});
