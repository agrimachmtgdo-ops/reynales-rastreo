import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisos, disponible, enBs, leerCifra, quienAprueba } from '../src/lib/erpPagos.ts';

test('leerCifra entiende coma decimal y punto de miles', () => {
  assert.equal(leerCifra('36.600,50'), 36600.5);
  assert.equal(leerCifra('1234.5'), 1234.5);
  assert.equal(leerCifra('40.000'), 40000); // punto de miles, como se escribe en Bolivia
  assert.equal(leerCifra(' 1 000,00 '), 1000);
  assert.equal(leerCifra(''), 0);
  assert.equal(leerCifra('abc'), 0);
  assert.equal(leerCifra('-5'), 0);
});

test('disponible = deuda menos lo que está en trámite, nunca negativo', () => {
  assert.equal(disponible(36600, 6600), 30000);
  assert.equal(disponible(1000, 1500), 0);
  assert.equal(disponible(-200, 0), 0);
});

test('enBs usa el tipo de cambio o 6,96 si falta', () => {
  assert.equal(enBs(100, 'BOB', 7), 100);
  assert.equal(enBs(100, 'USD', 7), 700);
  assert.equal(Math.round(enBs(100, 'USD', null) * 100) / 100, 696);
});

test('quienAprueba sigue erp_puede_aprobar', () => {
  assert.match(quienAprueba(5000, null, 'auxiliar_adm'), /Jefe administrativo financiero/);
  assert.match(quienAprueba(20000, null, 'auxiliar_adm'), /Gerente General/);
  assert.match(quienAprueba(50000, 'compra', 'gerente_general'), /Jefe administrativo financiero/);
  assert.equal(quienAprueba(5000, null, 'jefe_adm_financiero'), 'el Gerente General');
  assert.match(quienAprueba(90000, 'estiba', 'auxiliar_adm'), /o el Gerente General/);
  assert.equal(quienAprueba(90000, 'estiba', 'jefe_adm_financiero'), 'el Gerente General');
});

const base = { tipo: 'pago' as const, moneda: 'BOB' as const, medio: 'transferencia', tc: 6.96, disponible: 30000, tieneTercero: true, pendienteDocumento: null };

test('avisos: efectivo desde Bs 50.000 es error (también en dólares)', () => {
  assert.equal(avisos({ ...base, tipo: 'anticipo', monto: 50000, medio: 'efectivo' })[0].tono, 'error');
  assert.equal(avisos({ ...base, tipo: 'anticipo', monto: 49999, medio: 'efectivo' }).length, 0);
  assert.equal(avisos({ ...base, tipo: 'anticipo', moneda: 'USD', monto: 7200, medio: 'efectivo' })[0].tono, 'error');
});

test('avisos: pago mayor a lo disponible es error; anticipo no', () => {
  const a = avisos({ ...base, monto: 30000.01 });
  assert.equal(a.length, 1);
  assert.equal(a[0].tono, 'error');
  assert.match(a[0].texto, /anticipo/);
  assert.equal(avisos({ ...base, monto: 30000 }).length, 0);
  assert.equal(avisos({ ...base, tipo: 'anticipo', monto: 90000 }).length, 0);
  assert.match(avisos({ ...base, disponible: 0, monto: 10 })[0].texto, /No se le debe nada/);
});

test('avisos: pasar lo pendiente del documento solo advierte', () => {
  const a = avisos({ ...base, monto: 20000, pendienteDocumento: 15000 });
  assert.equal(a.length, 1);
  assert.equal(a[0].tono, 'espera');
  assert.equal(avisos({ ...base, monto: 0, pendienteDocumento: 15000 }).length, 0);
});
