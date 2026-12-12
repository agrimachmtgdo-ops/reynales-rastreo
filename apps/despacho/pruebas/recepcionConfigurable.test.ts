import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  alertasSalida, armarRubros, errorRubro, esMateriaPrima, limitesRecepcion, NOMBRE_RUBRO, RUBROS, rubrosPorOmision, sobreTope, tarasHabituales, totalPesadas,
} from '../src/lib/recepciones.ts';

test('«soya» sigue valiendo como materia prima', () => {
  assert.equal(esMateriaPrima('soya'), true);
  assert.equal(esMateriaPrima('materia_prima'), true);
  assert.equal(esMateriaPrima('aditivo'), false);
  assert.deepEqual(limitesRecepcion('materia_prima'), limitesRecepcion('soya'));
});

test('sin lista propia, la materia prima mide los mismos 8 rubros de la soya, en el mismo orden', () => {
  const r = rubrosPorOmision('materia_prima', 16, 3);
  assert.deepEqual(r.map((x) => x.rubro), [...RUBROS]);
  assert.deepEqual(r.map((x) => x.nombre), RUBROS.map((x) => NOMBRE_RUBRO[x]));
  assert.deepEqual(r.filter((x) => x.obligatorio).map((x) => x.rubro), ['humedad', 'impurezas']);
  assert.equal(r[0]!.minimo, 5);
  assert.equal(r[0]!.tope_alerta, 16);
  assert.equal(r[1]!.tope_alerta, 3);
  assert.deepEqual(rubrosPorOmision('aditivo').map((x) => `${x.rubro}:${x.minimo}:${x.obligatorio}`), ['humedad:2:true', 'impurezas:0:false']);
  assert.deepEqual(armarRubros([], 'materia_prima').map((x) => x.rubro), [...RUBROS], 'sin filas: los de siempre');
});

test('los errores de la muestra de soya dicen lo mismo que antes', () => {
  const [h, i, d] = rubrosPorOmision('materia_prima');
  assert.equal(errorRubro(h!, 4), 'La humedad va de 5 a 30 %.');
  assert.equal(errorRubro(h!, null), 'La humedad va de 5 a 30 %.');
  assert.equal(errorRubro(i!, null), 'Las impurezas van de 0 a 20 %.');
  assert.equal(errorRubro(i!, 21), 'Las impurezas van de 0 a 20 %.');
  assert.equal(errorRubro(d!, 101), 'Dañado va de 0 a 100 %.');
  assert.equal(errorRubro(d!, null), null, 'dañado es opcional');
  assert.equal(errorRubro(h!, 13.5), null);
});

test('un rubro propio (aflatoxina) usa su unidad, su rango y su tope', () => {
  const [af] = armarRubros([{ rubro: 'aflatoxina', nombre: 'Aflatoxina', unidad: 'ppb', minimo: 0, maximo: 500, obligatorio: true, tope_alerta: 20, orden: 3 }], 'materia_prima');
  assert.equal(errorRubro(af!, null), 'Escriba aflatoxina de la muestra.');
  assert.equal(errorRubro(af!, 900), 'Aflatoxina va de 0 a 500 ppb.');
  assert.equal(sobreTope(af!, 35), 'Aflatoxina sobre el tope de 20 ppb');
  assert.equal(sobreTope(af!, 12), null);
});

test('pesadas de la báscula de plataforma: suma, sacos y errores', () => {
  const t = totalPesadas([{ bruto: 520.5, tara: 1.5, sacos: 10 }, { bruto: 498, tara: 1, sacos: 10 }, { bruto: 260, tara: 0.5, sacos: 5 }]);
  assert.deepEqual(t, { bruto: 1278.5, tara: 3, neto: 1275.5, sacos: 25, error: null });
  assert.equal(totalPesadas([{ bruto: 46.2, tara: null, sacos: null }]).neto, 46.2);
  assert.equal(totalPesadas([]).error, 'Escriba al menos una pesada de la báscula de plataforma.');
  assert.equal(totalPesadas([{ bruto: 300, tara: null, sacos: null }, { bruto: 20, tara: 20, sacos: null }]).error,
    'Pesada 2: la tara (envase o tarima) no puede ser negativa ni igual o mayor que el peso.');
  assert.equal(totalPesadas([{ bruto: null, tara: null, sacos: null }]).error, 'Pesada 1: escriba el peso (mayor que 0 y hasta 75.000 kg).');
  assert.equal(totalPesadas([{ bruto: 300, tara: null, sacos: 0 }]).error, 'Pesada 1: los sacos van de 1 a 10.000.');
});

test('en plataforma solo cuenta la alerta del silo; el camión de materia prima, como siempre', () => {
  const base = { tipo: 'materia_prima' as const, placa: null, bruto: 700, tara: 0, habitual: { mediana: 15000, viajes: 5 }, tolerancia: 10, silo: null };
  assert.deepEqual(alertasSalida({ ...base, pesaje: 'plataforma' }), []);
  assert.deepEqual(alertasSalida({ ...base, pesaje: 'plataforma', silo: { codigo: 'S1', capacidadKg: 500, saldoKg: 0 } }).map((a) => a.tipo), ['silo_lleno']);
  assert.deepEqual(alertasSalida({ ...base, placa: '1960-AAA', bruto: 50000, tara: 2500 }).map((a) => a.tipo), ['tara_habitual', 'tara_baja', 'neto_fuera']);
});

test('la tara habitual no cuenta entregas en sacos ni filas sin placa', () => {
  const t = tarasHabituales([
    { placa: 'ABC', tara_kg: 15000, estado: 'cerrada', pesaje: 'camion' },
    { placa: 'ABC', tara_kg: 3, estado: 'cerrada', pesaje: 'plataforma' },
    { placa: null, tara_kg: 0, estado: 'cerrada', pesaje: 'plataforma' },
    { placa: 'ABC', tara_kg: 15200, estado: 'cerrada' },
  ]);
  assert.deepEqual(t, { ABC: { mediana: 15100, viajes: 2 } });
});
