import { test } from 'node:test';
import assert from 'node:assert/strict';
import { enEspera, sentido, textoContado, type ContadoRechazado } from '../src/lib/contadoImpago.ts';

const base: ContadoRechazado = { clase: 'nota', id: 'x', codigo: 'NV-1', estado: 'lista', rige: true, bloqueada: true, cliente: 'Cliente de prueba', moneda: 'BOB', falta: 500, cobro: 7, motivo: 'Devuelto', rechazado_en: '2026-12-28T15:00:00Z' };

test('Contado rechazado · bloqueada: dice qué falta y las dos formas de resolverlo', () => {
  const t = textoContado(base);
  assert.equal(t.tono, 'impide');
  assert.match(t.lineas[0]!, /C-7 se rechazó el 28\/12\/2026 \(«Devuelto»\) y faltan Bs 500,00/);
  assert.match(t.lineas.join(' '), /ERP › Cobros.*pago parcial no alcanza.*Gerencia la autoriza/);
});

test('Contado rechazado · Almacén y Portería lo ven sin importes', () => {
  const t = textoContado({ ...base, falta: undefined, cobro: undefined, motivo: undefined });
  assert.equal(t.tono, 'impide');
  assert.doesNotMatch(t.lineas.join(' '), /Bs|undefined/);
});

test('Contado rechazado · autorizada, anterior a la regla o ya salida: avisa y no impide', () => {
  const a = textoContado({ ...base, bloqueada: false, autorizacion: { numero: 3, por: 'Gerente de prueba', en: '2026-12-28T16:00:00Z', motivo: 'Paga contra entrega', referencia: 'Contrato 1', usos: 0 } });
  assert.equal(a.tono, 'avisa');
  assert.match(a.lineas[1]!, /Autorización 3 de Gerente de prueba, 28\/12\/2026: Paga contra entrega. Respaldo: Contrato 1/);
  assert.equal(textoContado({ ...base, rige: false, bloqueada: false }).tono, 'avisa');
  assert.equal(textoContado({ ...base, estado: 'salio', bloqueada: false }).tono, 'avisa');
});

test('Conciliación · el sentido del ajuste y el que espera confirmación', () => {
  assert.equal(sentido({ ajuste_pendiente: 0, moneda: 'BOB' }), null);
  assert.deepEqual(sentido({ ajuste_pendiente: -20, moneda: 'BOB' }), { texto: 'A favor del cliente', monto: 'Bs 20,00', aFavor: true });
  assert.deepEqual(sentido({ ajuste_pendiente: 5, moneda: 'USD' }), { texto: 'Falta cobrar', monto: '$us 5,00', aFavor: false });
  const j = { id: 'a', numero: 1, via: 'nota_credito', monto: -20, documento: null, motivo: 'x', propuso: null, registrado_en: '', decidio: null, motivo_decision: null, nota_credito: 1 } as const;
  assert.equal(enEspera({ ajustes: [{ ...j, estado: 'rechazado' }] }), null);
  assert.equal(enEspera({ ajustes: [{ ...j, estado: 'rechazado' }, { ...j, id: 'b', estado: 'propuesto' }] })?.id, 'b');
});
