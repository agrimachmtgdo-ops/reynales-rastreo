import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerPorFacturar, recibidosPorMoneda, totalesVentas, type Anticipo } from '../src/lib/ventas-libro.ts';

test('ventas por facturar se leen como números y se suman por moneda (Bs primero)', () => {
  const filas = leerPorFacturar([
    { pedido_id: 'a', codigo: 'P-1', tercero_id: 't', cliente: 'Granja', moneda: 'USD', valor_pedido: '1000', facturado: null, por_facturar: '1000', toneladas: '10', despachado_t: '5', despachado_sin_facturar: '500', cobrado_adelantado: '0', estado: 'abierto' },
    { pedido_id: 'b', codigo: 'P-2', tercero_id: 't', cliente: 'Granja', moneda: 'BOB', valor_pedido: 100000, facturado: 30000, por_facturar: 70000, toneladas: 100, despachado_t: 50, despachado_sin_facturar: 20000.105, cobrado_adelantado: 20000, estado: 'abierto' },
    { pedido_id: 'c', codigo: 'P-3', tercero_id: 'u', cliente: 'Otra', moneda: 'BOB', valor_pedido: 500, facturado: 0, por_facturar: 500, toneladas: 1, despachado_t: 0, despachado_sin_facturar: 0, cobrado_adelantado: 0, estado: 'abierto' },
  ]);
  assert.equal(filas[0]!.facturado, 0);
  assert.equal(filas[0]!.despachado_sin_facturar, 500);
  const t = totalesVentas(filas);
  assert.deepEqual(t.map((x) => x.moneda), ['BOB', 'USD']);
  assert.equal(t[0]!.porFacturar, 70500);
  assert.equal(t[0]!.despachado, 20000.11);
  assert.equal(t[0]!.pedidos, 2);
  assert.equal(t[1]!.cobrado, 0);
});

test('solo los anticipos recibidos cuentan como saldo a favor de clientes', () => {
  const a: Anticipo[] = [
    { origen: 'ventas', sentido: 'recibido', tercero: 'Granja', moneda: 'BOB', saldo: 25000, detalle: '', ruta: '' },
    { origen: 'compras', sentido: 'entregado', tercero: 'Proveedor', moneda: 'BOB', saldo: 9000, detalle: '', ruta: '' },
    { origen: 'ventas', sentido: 'recibido', tercero: 'Otra', moneda: 'BOB', saldo: 0.1, detalle: '', ruta: '' },
  ];
  assert.deepEqual(recibidosPorMoneda(a), [{ moneda: 'BOB', monto: 25000.1 }]);
  assert.deepEqual(recibidosPorMoneda([]), []);
});
