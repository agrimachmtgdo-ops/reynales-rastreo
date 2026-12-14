import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  disponibleNota, leerFacturasPedido, leerLibro, montoSugerido, rangoMes, resumenFacturasPedido, sumaEnLibro, totalesLibro,
  type DocumentoPedido, type EnvioPedido,
} from '../src/lib/ventas.ts';

const fila = (x: Record<string, unknown>) => ({
  id: String(Math.random()), tipo: 'factura', numero: '1', fecha: '2026-12-10', cliente_id: 'c', cliente: 'Cliente', pedido_id: null, pedido_codigo: null,
  moneda: 'USD', monto: '100', tc: '6.96', monto_bs: '696', dex_numero: null, dex_fecha: null, estado: 'vigente', origen: 'sistema',
  factura_id: null, factura_numero: null, motivo: null, a_favor: '0', saldo: null, vence_el: null, nota: null, archivo_ruta: null,
  registrado_por: null, anulado_motivo: null, ...x,
});

test('leerLibro convierte los montos a número', () => {
  const [d] = leerLibro([fila({ monto: '32220.50' })]);
  assert.equal(d!.monto, 32220.5);
  assert.equal(d!.saldo, null);
});

test('solo suman facturas vigentes y notas aprobadas', () => {
  assert.equal(sumaEnLibro({ tipo: 'factura', estado: 'vigente' }), true);
  assert.equal(sumaEnLibro({ tipo: 'factura', estado: 'anulada' }), false);
  assert.equal(sumaEnLibro({ tipo: 'nota_credito', estado: 'aprobada' }), true);
  assert.equal(sumaEnLibro({ tipo: 'nota_credito', estado: 'por_aprobar' }), false);
  assert.equal(sumaEnLibro({ tipo: 'nota_credito', estado: 'rechazada' }), false);
});

test('totales del libro por moneda: facturado menos notas aprobadas', () => {
  const t = totalesLibro(leerLibro([
    fila({ monto: '48330', monto_bs: '336376.8' }),
    fila({ monto: '32220', monto_bs: '224251.2' }),
    fila({ monto: '999', estado: 'anulada' }),
    fila({ tipo: 'nota_credito', estado: 'aprobada', monto: '1074', monto_bs: '7475.04' }),
    fila({ tipo: 'nota_credito', estado: 'por_aprobar', monto: '500' }),
    fila({ moneda: 'BOB', monto: '32200', tc: '1', monto_bs: '32200' }),
  ]));
  assert.equal(t.length, 2);
  assert.equal(t[0]!.moneda, 'USD');
  assert.equal(t[0]!.facturado, 80550);
  assert.equal(t[0]!.facturas, 2);
  assert.equal(t[0]!.notas, 1074);
  assert.equal(t[0]!.neto, 79476);
  assert.equal(t[0]!.netoBs, 553152.96);
  assert.equal(t[1]!.neto, 32200);
});

const envios: EnvioPedido[] = [
  { id: 'e1', numero: 1, toneladas: 30, estado: 'cumplido', despachado: 29.5, factura_mision: null, dex_mision: null, factura: 'A68' },
  { id: 'e2', numero: 2, toneladas: 30, estado: 'cumplido', despachado: 30, factura_mision: null, dex_mision: null, factura: null },
  { id: 'e3', numero: 3, toneladas: 30, estado: 'programado', despachado: 0, factura_mision: null, dex_mision: null, factura: null },
];
const doc = (x: Partial<DocumentoPedido>): DocumentoPedido => ({
  id: 'f1', tipo: 'factura', numero: 'A68', fecha: '2026-12-01', moneda: 'USD', monto: 0, estado: 'vigente', origen: 'sistema',
  dex_numero: null, dex_fecha: null, factura_id: null, motivo: null, a_favor: 0, nota: null, archivo_ruta: null, registrado_por: null,
  anulado_motivo: null, cuotas: [], envios: [], ...x,
});

test('resumen del pedido: facturado + falta facturar cuadra con las cuotas', () => {
  const docs = [doc({ monto: 48330 }), doc({ id: 'f2', monto: 1000, estado: 'anulada' }), doc({ id: 'n1', tipo: 'nota_credito', monto: 1074, estado: 'aprobada', factura_id: 'f1' })];
  const r = resumenFacturasPedido(80550, docs, 32220, envios);
  assert.equal(r.facturado, 48330);
  assert.equal(r.facturas, 1);
  assert.equal(r.notas, 1074);
  assert.equal(r.cuadra, true);
  assert.equal(r.enviosSinFactura, 1);
  assert.equal(r.toneladasSinFactura, 30);
  assert.equal(r.despachado, 59.5);
  assert.equal(resumenFacturasPedido(80550, docs, 30000, envios).cuadra, false);
});

test('monto sugerido: despachado × precio, sin pasar lo que falta facturar', () => {
  assert.equal(montoSugerido(envios, ['e2'], 537, 32220), 16110);
  assert.equal(montoSugerido(envios, ['e2', 'e3'], 537, 32220), 32220);
  assert.equal(montoSugerido(envios, [], 537, 32220), null);
  assert.equal(montoSugerido(envios, ['e2'], null, 32220), null);
});

test('disponible para notas descuenta aprobadas y por aprobar', () => {
  const f = { id: 'f1', monto: 32220 };
  const notas = [
    { tipo: 'nota_credito' as const, factura_id: 'f1', monto: 500, estado: 'aprobada' as const },
    { tipo: 'nota_credito' as const, factura_id: 'f1', monto: 220, estado: 'por_aprobar' as const },
    { tipo: 'nota_credito' as const, factura_id: 'f1', monto: 9000, estado: 'rechazada' as const },
    { tipo: 'nota_credito' as const, factura_id: 'otra', monto: 100, estado: 'aprobada' as const },
  ];
  assert.equal(disponibleNota(f, notas), 31500);
});

test('leerFacturasPedido acepta null y convierte números', () => {
  assert.equal(leerFacturasPedido(null), null);
  const r = leerFacturasPedido({ documentos: [{ id: 'f1', monto: '10', a_favor: null, cuotas: [{ id: 'q', numero: '2', monto: '10', saldo: '0', toneladas: null }], envios: [3] }], envios: [] });
  assert.equal(r!.documentos[0]!.monto, 10);
  assert.equal(r!.documentos[0]!.cuotas[0]!.numero, 2);
  assert.deepEqual(r!.documentos[0]!.envios, [3]);
});

test('rango del mes', () => {
  assert.deepEqual(rangoMes('2026-02'), { desde: '2026-02-01', hasta: '2026-02-28' });
  assert.deepEqual(rangoMes('2024-02'), { desde: '2024-02-01', hasta: '2024-02-29' });
  assert.equal(rangoMes('2026-13'), null);
  assert.equal(rangoMes('x'), null);
});
