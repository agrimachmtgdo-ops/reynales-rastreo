import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agendaCobranza, cartera, filtrarCartera, totalesCartera, vistaPreviaAjuste, type CuotaCxc } from '../src/lib/cobranzas.ts';

const HOY = '2026-12-13';
const Q = (x: Partial<CuotaCxc>): CuotaCxc => ({
  id: 'q', cliente_id: 'c', pedido_id: 'p', pedido_codigo: 'PED', numero: 1, origen: 'pedido', toneladas: null, precio_t: null,
  moneda: 'USD', monto: 1000, ajustes: 0, pagado: 0, pagado_confirmado: 0, saldo: 1000, termino: 'credito', vence_regla: 'fecha',
  vence_dias: null, vence_hecho: null, vence_el: null, factura_numero: null, factura_fecha: null, nota: null, estado: 'sin_vencimiento',
  dias_vencida: null, ...x,
});

// Datos de producción del 13-dic.
const cari = Q({ id: 'cari', cliente_id: 'cari', origen: 'saldo_inicial', monto: 32220, saldo: 32220, saldo_confirmado: 32220, estado: 'por_vencer', vence_el: '2026-12-14', factura_numero: '70', factura_fecha: '2026-12-10' });
const moli = Q({ id: 'moli', cliente_id: 'moli', monto: 72500, saldo: 72500, saldo_confirmado: 72500, termino: 'anticipado', estado: 'por_vencer', vence_el: '2026-12-14', factura_numero: '136/26', factura_fecha: '2026-12-10' });
const alex = Q({ id: 'alex', cliente_id: 'alex', moneda: 'BOB', monto: 32200, saldo: 32200, saldo_confirmado: 32200, termino: 'anticipado', estado: 'vencida', vence_el: '2026-12-11', dias_vencida: 2 });
const molinorte = Q({ id: 'mn', cliente_id: 'mn', monto: 213150, saldo: 213150, saldo_confirmado: 213150, termino: 'contra_documentos', vence_regla: 'hecho' });
const todas = [cari, moli, alex, molinorte];

test('K2: agenda del día separa vencidas, próximas y sin fecha', () => {
  const a = agendaCobranza(todas, HOY);
  assert.deepEqual(a.vencidas.map((f) => f.cuota.id), ['alex']);
  assert.deepEqual(a.semana.map((f) => f.cuota.id), ['moli', 'cari']);
  assert.equal(a.semana[0]!.dias, 1);
  assert.deepEqual(a.sinFecha.map((f) => f.cuota.id), ['mn']);
});

test('K2: la agenda ignora lo pagado y lo no exigible con fecha', () => {
  const pagada = Q({ id: 'p', saldo: 0, saldo_confirmado: 0, estado: 'pagada', vence_el: '2026-12-01', factura_fecha: '2026-11-01' });
  const sinFactura = Q({ id: 's', vence_el: '2026-12-15' });
  const a = agendaCobranza([pagada, sinFactura], HOY);
  assert.equal(a.vencidas.length + a.semana.length + a.sinFecha.length, 0);
});

test('K2: lo avisado sigue en la agenda y se informa como por confirmar', () => {
  const avisada = { ...cari, saldo: 0, saldo_confirmado: 32220, estado: 'por_confirmar' as const };
  const a = agendaCobranza([avisada], HOY);
  assert.equal(a.semana[0]!.saldo, 32220);
  assert.equal(a.semana[0]!.porConfirmar, 32220);
  const fila = cartera([avisada], HOY)[0]!;
  assert.equal(fila.saldo, 32220);
  assert.equal(fila.porConfirmar, 32220);
});

test('K2: totales de la cartera por moneda y próximo cobro', () => {
  const filas = cartera(todas, HOY);
  const usd = totalesCartera(filas, 'USD');
  assert.equal(usd.saldo, 104720);
  assert.equal(usd.proximo7, 104720);
  assert.equal(usd.porFacturar, 213150);
  assert.equal(usd.clientes, 2);
  const bs = totalesCartera(filas, 'BOB');
  assert.equal(bs.vencido, 32200);
  assert.equal(bs.conVencido, 1);
  assert.equal(filas.find((f) => f.cliente_id === 'cari')!.proximoCobro, '2026-12-14');
  assert.equal(filas.find((f) => f.cliente_id === 'alex')!.proximoCobro, null);
});

test('K2: filtros de la lista de clientes', () => {
  const filas = cartera(todas, HOY);
  assert.deepEqual(filtrarCartera(filas, 'vencido').map((f) => f.cliente_id), ['alex']);
  assert.equal(filtrarCartera(filas, 'semana').length, 2);
  assert.equal(filtrarCartera(filas, 'confirmar').length, 0);
  assert.equal(filtrarCartera(filas, 'todos').length, 4);
});

test('K2: vista previa del ajuste por toneladas', () => {
  const q = { toneladas: 60, precio_t: 537, monto: 32220, ajustes: 0, pagado_confirmado: 0 };
  assert.deepEqual(vistaPreviaAjuste(q, 58), { tipo: 'credito', monto: 1074, montoNuevo: 31146, saldoNuevo: 31146 });
  assert.equal(vistaPreviaAjuste(q, 61)!.tipo, 'debito');
  assert.equal(vistaPreviaAjuste(q, 60)!.tipo, null);
  assert.equal(vistaPreviaAjuste({ ...q, precio_t: null }, 58), null);
});
