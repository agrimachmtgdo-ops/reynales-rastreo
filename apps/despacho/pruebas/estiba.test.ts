import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lunesDe, montoCuadrilla, montoEstiba, repartoRelevo, resumenSemana, semanaTerminada, textoSemana, textoUnidades, unidadesEstiba, type Unidades, montoTrabajos, textoTrabajos, fechaBolivia } from '../src/lib/estiba.ts';

test('lunes de la semana', () => {
  assert.equal(lunesDe('2026-12-02'), '2026-11-30'); // miércoles
  assert.equal(lunesDe('2026-11-30'), '2026-11-30'); // lunes
  assert.equal(lunesDe('2026-12-06'), '2026-11-30'); // domingo
});

test('texto de la semana', () => {
  assert.equal(textoSemana('2026-11-23'), '23 al 29 de noviembre');
  assert.equal(textoSemana('2026-11-30'), '30 de noviembre al 6 de diciembre');
  assert.equal(textoSemana('2026-12-28'), '28 de diciembre de 2026 al 3 de enero de 2027');
});

test('la semana se paga desde el lunes siguiente', () => {
  assert.equal(semanaTerminada('2026-11-23', '2026-11-29'), false);
  assert.equal(semanaTerminada('2026-11-23', '2026-11-30'), true);
});

test('se pagan los sacos contados; la diferencia va a la presentación con más unidades', () => {
  const lotes = [
    { presentacion: 'saco_50', unidades: 300, kg: 15000 },
    { presentacion: 'saco_50', unidades: 280, kg: 14000 },
    { presentacion: 'big_bag_1200', unidades: 2, kg: 2400 },
  ];
  assert.deepEqual(unidadesEstiba(lotes, 584), { saco_50: 582, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba(lotes, null), { saco_50: 580, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba([{ presentacion: 'granel', unidades: null, kg: 26000 }], null), { granel: 26 });
});

test('monto con tarifas; sin tarifa no hay monto', () => {
  assert.equal(montoEstiba({ saco_50: 582, big_bag_1200: 2 }, { saco_50: 0.5, big_bag_1200: 7 }), 305);
  assert.equal(montoEstiba({ granel: 26 }, { saco_50: 0.5 }), null);
  assert.equal(textoUnidades({ saco_50: 580, big_bag_1200: 1, granel: 26 }), '580 sacos de 50 kg · 1 big bag · 26 t a granel');
});

test('relevo: la primera cuadrilla se lleva sus sacos y la segunda el resto', () => {
  assert.deepEqual(repartoRelevo({ saco_50: 580 }, 320), { primera: { saco_50: 320 }, segunda: { saco_50: 260 } });
});

test('relevo con dos presentaciones: proporción de los lotes y suma exacta', () => {
  const r = repartoRelevo({ saco_50: 400, saco_40: 200 }, 301);
  assert.deepEqual(r.primera, { saco_50: 201, saco_40: 100 });
  assert.deepEqual(r.segunda, { saco_50: 199, saco_40: 100 });
});

test('relevo: el granel va entero a la segunda y el conteo se limita al total', () => {
  assert.deepEqual(repartoRelevo({ saco_50: 100, granel: 5 }, 40), { primera: { saco_50: 40 }, segunda: { saco_50: 60, granel: 5 } });
  assert.deepEqual(repartoRelevo({ saco_50: 100 }, 150), { primera: { saco_50: 100 }, segunda: {} });
  assert.deepEqual(repartoRelevo({ granel: 26 }, 0), { primera: {}, segunda: { granel: 26 } });
});

test('la cuadrilla de planta no cobra estiba', () => {
  assert.equal(montoCuadrilla({ saco_50: 320 }, { saco_50: 0.4 }, 'planta'), 0);
  assert.equal(montoCuadrilla({ saco_50: 260 }, { saco_50: 0.4 }, 'externa'), 104);
  assert.equal(montoCuadrilla({ saco_50: 260 }, {}, 'externa'), null);
});

test('cifras de la semana: relevo cuenta una vez, la planta no entra en «Pagadas» y se estima lo sin cuadrilla', () => {
  const cam = (id: string, u: Unidades) => ({ asignacion_id: id, mision_id: 'm', mision: 'MSN', placa: null, fin_carga: '2026-12-01T12:00:00Z', unidades: u });
  const r = resumenSemana(
    [
      { cuadrilla_id: 'p', nombre: 'Planta', jefe: 'E', tipo: 'planta', camiones: 1, unidades: { saco_50: 300 }, sin_tarifa: false, detalle: [cam('A', { saco_50: 300 })], total: 0 },
      { cuadrilla_id: 'v', nombre: 'Valientes', jefe: 'R', tipo: 'externa', camiones: 1, unidades: { saco_50: 300 }, sin_tarifa: false, detalle: [cam('A', { saco_50: 300 })], total: 210 },
    ],
    [cam('B', { saco_50: 580 }), cam('C', { saco_50: 600 }), cam('D', { saco_50: 600 })],
    { saco_50: 0.7 },
  );
  assert.equal(r.camiones, 4);
  assert.equal(r.unidades.saco_50, 2380);
  assert.equal(r.externas, 1);
  assert.equal(r.pagadas, 0);
  assert.equal(r.porPagar, 210);
  assert.equal(r.unidadesSinCuadrilla.saco_50, 1780);
  assert.equal(r.estimadoSinCuadrilla, 1246);
  assert.equal(resumenSemana([], [cam('B', { big_bag_1200: 2 })], { saco_50: 0.7 }).estimadoSinCuadrilla, null);
});

test('P1b: monto de trabajos adicionales (por saco y por camión; planta no cobra; sin precio = null)', () => {
  const precios = { et: 0.2, pa: 15 };
  const hechos = [{ trabajo_id: 'et', cantidad: 600 }, { trabajo_id: 'pa', cantidad: 1 }];
  assert.equal(montoTrabajos(hechos, precios), 135);
  assert.equal(montoTrabajos(hechos, precios, 'planta'), 0);
  assert.equal(montoTrabajos([{ trabajo_id: 'co', cantidad: 10 }], precios), null);
  assert.equal(montoTrabajos([], precios), 0);
});

test('P1b: texto de trabajos', () => {
  assert.equal(textoTrabajos([{ nombre: 'Etiquetado', unidad: 'saco', cantidad: 600 }, { nombre: 'Paletizado', unidad: 'camion', cantidad: 1 }]),
    'Etiquetado 600 sacos · Paletizado');
  assert.equal(textoTrabajos(undefined), '');
});

test('P1b: el estimado sin cuadrilla usa el monto de la base (tarifa del día y trabajos)', () => {
  const cam = (id: string, monto: number | null) => ({ asignacion_id: id, mision_id: 'm', mision: 'M', placa: null, fin_carga: '2026-12-01T12:00:00Z', unidades: { saco_50: 400 }, monto });
  assert.equal(resumenSemana([], [cam('A', 360), cam('B', 400)], { saco_50: 0.7 }).estimadoSinCuadrilla, 760);
  assert.equal(resumenSemana([], [cam('A', 360), cam('B', null)], { saco_50: 0.7 }).estimadoSinCuadrilla, null);
});

test('P1b: fecha de Bolivia de un cierre (UTC−4)', () => {
  assert.equal(fechaBolivia('2026-12-02T03:30:00Z'), '2026-12-01');
  assert.equal(fechaBolivia('2026-12-02T04:30:00Z'), '2026-12-02');
});
