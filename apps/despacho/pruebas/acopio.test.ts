import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  campoDe, cuentaBoleta, fechaBoleta, kgTexto, leerCsv, leerEntero, leerPlanillaProductores, leerTaraSaco, numeroBoleta, redondearKg, separadorDe,
  taraDistinta,
} from '../src/lib/acopio.ts';

test('CSV: separador de Excel en español («;»), coma o tabulador', () => {
  assert.equal(separadorDe('Nombre;CI;Comunidad'), ';');
  assert.equal(separadorDe('Nombre,CI,Comunidad'), ',');
  assert.equal(separadorDe('Nombre\tCI'), '\t');
  assert.equal(separadorDe('"Pérez, Juan";123'), ';', 'la coma dentro de comillas no cuenta');
  assert.equal(separadorDe('Nombre'), ';');
});

test('CSV: comillas, comillas dobles, BOM, saltos de Windows y filas vacías', () => {
  const t = '﻿Nombre;CI\r\n"Pérez; Juan";"7.123.456"\r\n;\r\n"Dice ""hola""";99\r\n"Varias\nlíneas";1';
  assert.deepEqual(leerCsv(t), [['Nombre', 'CI'], ['Pérez; Juan', '7.123.456'], ['Dice "hola"', '99'], ['Varias\nlíneas', '1']]);
  assert.deepEqual(leerCsv(''), []);
  assert.deepEqual(leerCsv('a,b\n1,2\n'), [['a', 'b'], ['1', '2']]);
});

test('encabezados: sin tildes ni mayúsculas, con los nombres de siempre', () => {
  assert.equal(campoDe('C.I.'), 'documento');
  assert.equal(campoDe('CI o NIT'), 'documento');
  assert.equal(campoDe('NIT'), 'documento');
  assert.equal(campoDe(' Teléfono '), 'telefono');
  assert.equal(campoDe('Celular'), 'telefono');
  assert.equal(campoDe('COMUNIDAD'), 'zona');
  assert.equal(campoDe('Municipio'), 'municipio');
  assert.equal(campoDe('Nombre y apellido'), 'nombre');
  assert.equal(campoDe('Código'), 'codigo');
  assert.equal(campoDe('Hectáreas'), null);
});

test('planilla de productores: arma las filas y avisa lo que falta', () => {
  const r = leerPlanillaProductores('Nombre;CI;Comunidad;Municipio;Celular;Hectáreas\nJuan  Pérez ;7.123.456;Rosal;Monteagudo;71234567;3\nAna;;;;;\n');
  assert.ok(r.ok);
  if (!r.ok) return;
  assert.deepEqual(r.columnas, ['nombre', 'documento', 'zona', 'municipio', 'telefono']);
  assert.deepEqual(r.ignoradas, ['Hectáreas']);
  assert.deepEqual(r.filas, [
    { nombre: 'Juan Pérez', documento: '7.123.456', zona: 'Rosal', municipio: 'Monteagudo', telefono: '71234567' },
    { nombre: 'Ana' },
  ]);
  const sinCi = leerPlanillaProductores('Nombre;Comunidad\nJuan;Rosal');
  assert.ok(!sinCi.ok && /CI o NIT/.test(sinCi.mensaje));
  const doble = leerPlanillaProductores('Nombre;CI;NIT\nJuan;1;2');
  assert.ok(!doble.ok && /dos veces/.test(doble.mensaje));
  const vacia = leerPlanillaProductores('Nombre;CI\n');
  assert.ok(!vacia.ok && /no hay productores/.test(vacia.mensaje));
  assert.ok(!leerPlanillaProductores('').ok);
  const grande = leerPlanillaProductores('Nombre;CI\n' + 'A;1\n'.repeat(3001));
  assert.ok(!grande.ok && /hasta 3\.000/.test(grande.mensaje));
});

test('números escritos a mano: sacos y peso del saco vacío', () => {
  assert.equal(leerEntero('120'), 120);
  assert.equal(leerEntero('1.200'), 1200);
  assert.equal(leerEntero(''), null);
  assert.ok(Number.isNaN(leerEntero('12,5')));
  assert.equal(leerTaraSaco('0,15'), 0.15);
  assert.equal(leerTaraSaco('0.2 kg'), 0.2);
  assert.equal(leerTaraSaco(' '), null);
  assert.ok(Number.isNaN(leerTaraSaco('poco')));
});

test('boleta: suma de pesadas, tara de sacos redondeada a 0,1 kg y neto (igual que la base)', () => {
  const c = cuentaBoleta([{ bruto: '520,5', sacos: '10' }, { bruto: '', sacos: '' }, { bruto: '430', sacos: '8' }, { bruto: '328', sacos: '7' }], 0.15);
  assert.equal(c.error, null);
  assert.deepEqual(c.pesadas, [{ bruto_kg: 520.5, sacos: 10 }, { bruto_kg: 430, sacos: 8 }, { bruto_kg: 328, sacos: 7 }]);
  assert.equal(c.bruto, 1278.5);
  assert.equal(c.sacos, 25);
  assert.equal(c.tara, 3.8); // 25 × 0,15 = 3,75 → 3,8
  assert.equal(c.neto, 1274.7);
  // Sin tara de sacos (peso del saco vacío 0).
  assert.equal(cuentaBoleta([{ bruto: '1.000', sacos: '20' }], 0).neto, 1000);
});

test('boleta: errores claros antes de enviar', () => {
  assert.equal(cuentaBoleta([{ bruto: '', sacos: '' }], 0.15).error, 'Escriba al menos una pesada.');
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '' }], 0.15).error!, /^Pesada 1: escriba cuántos sacos/);
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '10' }, { bruto: 'abc', sacos: '3' }], 0.15).error!, /^Pesada 2: escriba el peso/);
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '2,5' }], 0.15).error!, /entero/);
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '10' }], null).error!, /saco vacío/);
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '10' }], 6).error!, /de 0 a 5 kg/);
  assert.match(cuentaBoleta([{ bruto: '1', sacos: '10' }], 0.15).error!, /^La tara de los sacos \(1,5 kg\)/);
  assert.match(cuentaBoleta([{ bruto: '50.000', sacos: '100' }, { bruto: '30.000', sacos: '100' }], 0.15).error!, /pasa de 75\.000/);
  assert.match(cuentaBoleta(Array.from({ length: 201 }, () => ({ bruto: '10', sacos: '1' })), 0).error!, /200 pesadas/);
});

test('textos de la boleta', () => {
  assert.equal(numeroBoleta(1001), 'N.º 001001');
  assert.equal(numeroBoleta(12345678), 'N.º 12345678');
  assert.equal(fechaBoleta('2027-10-06'), '06/10/2027');
  assert.equal(kgTexto(1274.7), '1.274,7 kg');
  assert.equal(kgTexto(null), '—');
});

test('redondeo a 0,1 kg como la base (round de numeric): hacia arriba desde ,05, sin errores de coma flotante', () => {
  assert.equal(redondearKg(1.45), 1.5); // 1,45 × 10 en binario da 14,4999…
  assert.equal(redondearKg(100.25), 100.3);
  assert.equal(redondearKg(100.35), 100.4);
  assert.equal(redondearKg(1.04), 1);
  assert.equal(redondearKg(520.5), 520.5);
  assert.equal(redondearKg(0.05), 0.1);
});

test('boleta: los pesos se envían tal como se escribieron y la vista previa redondea igual que la base', () => {
  // Mismo caso que la prueba SQL 431: 100,25 → 100,3; 100,35 → 100,4; tara 3 × 0,15 = 0,45 → 0,5.
  const c = cuentaBoleta([{ bruto: '100,25', sacos: '1' }, { bruto: '100,35', sacos: '2' }], 0.15);
  assert.equal(c.error, null);
  assert.deepEqual(c.pesadas, [{ bruto_kg: 100.25, sacos: 1 }, { bruto_kg: 100.35, sacos: 2 }], 'sin redondear: redondea la base');
  assert.equal(c.bruto, 200.7);
  assert.equal(c.tara, 0.5);
  assert.equal(c.neto, 200.2);
  assert.equal(cuentaBoleta([{ bruto: '1,45', sacos: '1' }, { bruto: '1,45', sacos: '1' }], 0).bruto, 3);
  // Un peso que redondeado queda en 0 no vale, como en la base.
  assert.match(cuentaBoleta([{ bruto: '0,04', sacos: '1' }], 0).error!, /^Pesada 1: escriba el peso/);
});

test('boleta: hasta 100.000 sacos, con mensaje claro', () => {
  const muchas = Array.from({ length: 11 }, () => ({ bruto: '1000', sacos: '10000' }));
  assert.equal(cuentaBoleta(muchas, 0.15).error, 'Una boleta lleva hasta 100.000 sacos (esta suma 110.000): registre otra boleta.');
});

test('boleta sin peso de saco vacío (no lo cambia quien registra): solo se revisan las pesadas', () => {
  const c = cuentaBoleta([{ bruto: '500', sacos: '10' }], null, false);
  assert.equal(c.error, null);
  assert.equal(c.tara, 0);
  assert.match(cuentaBoleta([{ bruto: '', sacos: '3' }], null, false).error!, /^Pesada 1: escriba el peso/);
  assert.match(cuentaBoleta([{ bruto: '500', sacos: '10' }], -1).error!, /de 0 a 5 kg/);
});

test('peso de saco vacío distinto de la configuración', () => {
  assert.equal(taraDistinta({ tara_saco_kg: 0.15, tara_saco_config_kg: 0.15 }), false);
  assert.equal(taraDistinta({ tara_saco_kg: 0.2, tara_saco_config_kg: 0.15 }), true);
  assert.equal(taraDistinta({ tara_saco_kg: 0, tara_saco_config_kg: 0.15 }), true);
});
