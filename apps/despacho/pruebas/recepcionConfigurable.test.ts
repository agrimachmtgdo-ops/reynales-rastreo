import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  alertasSalida, armarCastigosPropios, armarRubros, errorRubro, esMateriaPrima, esPlataforma, leerSacos, limitesRecepcion, NOMBRE_RUBRO, placaTexto,
  problemasRubros, RUBROS, rubrosPorOmision, sobreMaximoAceptar, sobreTope, tarasHabituales, totalPesadas,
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

test('una entrega en sacos sin placa se muestra como «Entrega en sacos», nunca «null»', () => {
  assert.equal(placaTexto(null), 'Entrega en sacos');
  assert.equal(placaTexto(''), 'Entrega en sacos');
  assert.equal(placaTexto('  '), 'Entrega en sacos');
  assert.equal(placaTexto('1960-AAA'), '1960-AAA');
  assert.equal(esPlataforma({ pesaje: 'plataforma' }), true);
  assert.equal(esPlataforma({ pesaje: 'camion' }), false);
  assert.equal(esPlataforma({}), false, 'filas de antes (sin pesaje): camión');
});

test('los sacos se leen igual en cada pesada y en el total: «1.000» es mil; con decimales no vale', () => {
  assert.equal(leerSacos('1.000'), 1000);
  assert.equal(leerSacos('12.500'), 12500);
  assert.equal(leerSacos(' 25 '), 25);
  assert.equal(leerSacos(''), null);
  assert.equal(leerSacos(null), null);
  assert.ok(Number.isNaN(leerSacos('2,5')));
  assert.ok(Number.isNaN(leerSacos('2.5')));
  assert.ok(Number.isNaN(leerSacos('diez')));
  assert.equal(totalPesadas([{ bruto: 300, tara: null, sacos: 1.5 }]).error, 'Pesada 1: los sacos se cuentan enteros (sin decimales), de 1 a 10.000.');
  assert.equal(totalPesadas([{ bruto: 300, tara: null, sacos: Number.NaN }]).error, 'Pesada 1: los sacos se cuentan enteros (sin decimales), de 1 a 10.000.');
});

test('rango de la muestra como la base: humedad e impurezas se redondean; los demás rubros no', () => {
  const [h, i, d] = rubrosPorOmision('materia_prima');
  assert.equal(errorRubro(h!, 30.04), null, '30,04 % vale como 30,0 %');
  assert.equal(errorRubro(h!, 4.96), null, '4,96 % vale como 5,0 %');
  assert.equal(errorRubro(h!, 4.9), 'La humedad va de 5 a 30 %.');
  assert.equal(errorRubro(i!, 20.04), null);
  assert.equal(errorRubro(d!, 100.04), 'Dañado va de 0 a 100 %.', '100,04 no vale');
  assert.equal(errorRubro(d!, 100), null);
});

test('el máximo para aceptar y el máximo de un castigo propio impiden «Aceptar»; el tope solo avisa', () => {
  const rubros = armarRubros([
    { rubro: 'humedad', nombre: 'Humedad', unidad: '%', minimo: 4, maximo: 20, obligatorio: true, tope_alerta: 12, orden: 1 },
    { rubro: 'aflatoxina', nombre: 'Aflatoxina', unidad: 'ppb', minimo: 0, maximo: 500, obligatorio: true, tope_alerta: 10, maximo_aceptar: 20, orden: 2 },
  ], 'materia_prima');
  const af = rubros.find((r) => r.rubro === 'aflatoxina')!;
  assert.equal(af.maximo_aceptar, 20);
  assert.equal(sobreMaximoAceptar(af, 20), null, 'en el máximo todavía se acepta');
  assert.equal(sobreMaximoAceptar(af, 20.5), 'Aflatoxina sobre su máximo');
  assert.equal(sobreMaximoAceptar(rubros[0]!, 19), null, 'sin máximo para aceptar: solo el tope avisa');
  const v = (x: Record<string, number>) => (r: string) => x[r] ?? null;
  assert.deepEqual(problemasRubros(rubros, v({ humedad: 15, aflatoxina: 15 }), [], []), []);
  assert.deepEqual(problemasRubros(rubros, v({ humedad: 15, aflatoxina: 25 }), [], []), ['Aflatoxina sobre su máximo']);
  const propios = armarCastigosPropios([
    { rubro: 'humedad', tramos: [{ desde: 13, relacion: 1 }], maximo: 18, obligatorio: true },
    { rubro: 'aflatoxina', tramos: [{ desde: 4, relacion: 0.1 }], maximo: 15, obligatorio: false },
  ], rubros);
  assert.deepEqual(propios.map((c) => `${c.rubro}:${c.nombre}:${c.unidad}:${c.maximo}`), ['aflatoxina:Aflatoxina:ppb:15'], 'solo los rubros propios');
  assert.deepEqual(problemasRubros(rubros, v({ aflatoxina: 18 }), propios, []), ['Aflatoxina sobre su máximo'], 'sobre el máximo del castigo, una sola vez');
  assert.deepEqual(problemasRubros(rubros, v({ aflatoxina: 25 }), propios, ['aflatoxina']), [], 'no repite lo que ya dijo la tabla');
});
