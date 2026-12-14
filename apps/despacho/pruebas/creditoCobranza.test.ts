import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  antiguedadPorCliente, estadoGestion, leerAntiguedad, leerControl, leerCredito, puedeConfirmar, totalesAntiguedad, TRAMOS,
} from '../src/lib/creditoCobranza.ts';

test('nueve tramos en orden', () => {
  assert.deepEqual(TRAMOS.map((t) => t.id), ['por_vencer', 'hoy', 'd1_7', 'd8_15', 'd16_30', 'd31_60', 'd61_90', 'd90', 'sin_fecha']);
});

test('antigüedad por cliente y moneda, ordenada por lo vencido', () => {
  const filas = leerAntiguedad([
    { cliente_id: 'a', cliente: 'Alfa', moneda: 'USD', tramo: 'por_vencer', monto: '1000', cuotas: 1 },
    { cliente_id: 'b', cliente: 'Beta', moneda: 'USD', tramo: 'd8_15', monto: '25000', cuotas: 1 },
    { cliente_id: 'b', cliente: 'Beta', moneda: 'USD', tramo: 'sin_fecha', monto: '500', cuotas: 1 },
    { cliente_id: 'b', cliente: 'Beta', moneda: 'BOB', tramo: 'd90', monto: '32200', cuotas: 1 },
  ]);
  const r = antiguedadPorCliente(filas);
  assert.equal(r.length, 3);
  assert.equal(r[0]!.moneda, 'BOB');
  assert.equal(r[0]!.vencido, 32200);
  const betaUsd = r.find((x) => x.cliente_id === 'b' && x.moneda === 'USD')!;
  assert.equal(betaUsd.total, 25500);
  assert.equal(betaUsd.vencido, 25000);
  assert.equal(betaUsd.tramos.sin_fecha, 500);
  const t = totalesAntiguedad(r);
  assert.equal(t[0]!.moneda, 'USD');
  assert.equal(t[0]!.total, 26500);
  assert.equal(t[0]!.tramos.por_vencer, 1000);
});

test('leerCredito conserva «sin límite» como null', () => {
  const [c] = leerCredito([{ moneda: 'USD', limite: null, deuda: '30000', por_facturar: '20000', libre: null }]);
  assert.equal(c!.limite, null);
  assert.equal(c!.libre, null);
  assert.equal(c!.deuda, 30000);
});

test('control del pedido: se confirma si cabe o si gerencia aprobó', () => {
  assert.equal(puedeConfirmar(null), true);
  assert.equal(puedeConfirmar(leerControl({ aplica: false, razon: 'anticipado' })), true);
  assert.equal(puedeConfirmar(leerControl({ aplica: true, moneda: 'USD', monto_pedido: 10000, pasa: false })), true);
  const pasa = leerControl({ aplica: true, moneda: 'USD', monto_pedido: 10000, pasa: true, exceso: '5000', aprobado: false,
    aprobacion: { id: 'x', estado: 'solicitada', monto_pedido: '10000', motivo: 'Buen cliente', nota: null } });
  assert.equal(puedeConfirmar(pasa), false);
  assert.equal(pasa!.exceso, 5000);
  assert.equal(pasa!.aprobacion!.estado, 'solicitada');
  assert.equal(puedeConfirmar(leerControl({ aplica: true, moneda: 'USD', pasa: true, aprobado: true })), true);
});

test('estado de una gestión', () => {
  const hoy = '2026-12-20';
  const base = { tipo: 'promesa' as const, estado: 'abierta' as const, promesa_fecha: '2026-12-22', proxima_fecha: null };
  assert.equal(estadoGestion(base, hoy).texto, 'Abierta');
  assert.equal(estadoGestion({ ...base, promesa_fecha: '2026-12-19' }, hoy).texto, 'Promesa vencida');
  assert.equal(estadoGestion({ ...base, estado: 'cumplida' }, hoy).tono, 'verde');
  assert.equal(estadoGestion({ ...base, tipo: 'disputa', promesa_fecha: null }, hoy).texto, 'Disputa abierta');
  assert.equal(estadoGestion({ ...base, tipo: 'contacto', promesa_fecha: null, proxima_fecha: '2026-12-18' }, hoy).texto, 'Acción atrasada');
});
