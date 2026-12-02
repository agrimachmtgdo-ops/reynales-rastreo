import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularPlan, celdaT, claseStock, nombreDia, repartirSinFecha } from '../src/lib/planProduccion.ts';

const HOY = '2026-12-02'; // miércoles
const harina = { producto_id: 'h', nombre: 'Harina Integral', capacidadKg: 145_000, diasLiberacion: 3, seguridadKg: 29_000 };
const soya = { producto_id: 's', nombre: 'Soya en grano', capacidadKg: 150_000, diasLiberacion: 1, seguridadKg: 29_000 };

test('envíos sin fecha: se reparten en los lunes hasta la fecha límite', () => {
  const partes = repartirSinFecha(290_000, HOY, '2027-01-29');
  assert.equal(partes.length, 8);
  assert.equal(partes[0].fecha, '2026-12-07');
  assert.equal(partes[7].fecha, '2027-01-25');
  assert.equal(partes[0].kg, 36_250);
  assert.deepEqual(repartirSinFecha(10_000, HOY, '2026-12-04'), [{ fecha: HOY, kg: 10_000 }]);
  assert.equal(nombreDia('2026-12-07'), 'Lun');
});

test('harina: atrasado hoy, envío del 07/12, se libera en 3 días', () => {
  const plan = calcularPlan(harina, { liberadoKg: 116_000, enProcesoKg: 500 },
    [{ producto_id: 'h', kg: 116_000, fecha: '2026-11-30' }, { producto_id: 'h', kg: 290_000, fecha: '2026-12-07' }], HOY, new Set());
  assert.equal(plan.atrasadoKg, 116_000);
  assert.deepEqual(plan.dias.slice(0, 4).map((d) => d.producirKg), [28_500, 145_000, 145_000, 0]);
  assert.equal(plan.producirKg, 318_500);
  assert.equal(plan.producirHasta, '2026-12-04');
  assert.deepEqual(plan.quiebre, { fecha: '2026-12-07', faltaKg: 289_500 });
  assert.equal(plan.dias[5].stockKg, 29_000);
  assert.equal(plan.tardeKg, 0);
  assert.ok(plan.dias.every((d) => d.producirKg <= 145_000));
  assert.ok(Math.abs((plan.diasPlanta ?? 0) - 2.2) < 0.01);
});

test('soya: quiebre mañana, sin fecha repartido y ningún día bajo el stock de seguridad después', () => {
  const demanda = [
    { producto_id: 's', kg: 119_000, fecha: '2026-12-03' }, { producto_id: 's', kg: 29_000, fecha: '2026-12-05' },
    { producto_id: 's', kg: 29_000, fecha: '2026-12-10' }, { producto_id: 's', kg: 29_000, fecha: '2026-12-12' },
    { producto_id: 's', kg: 290_000, fecha: null, hasta: '2027-01-29' }, { producto_id: 'otro', kg: 1_000, fecha: '2026-12-03' },
  ];
  const plan = calcularPlan(soya, { liberadoKg: 102_000, enProcesoKg: 0 }, demanda, HOY, new Set(['2026-12-13']));
  assert.deepEqual(plan.quiebre, { fecha: '2026-12-03', faltaKg: 17_000 });
  assert.equal(plan.dias[0].producirKg, 46_000);
  assert.equal(plan.sinFechaKg, 290_000);
  assert.equal(plan.dias[5].sinFechaKg, 36_250);
  assert.ok(plan.dias.slice(1).every((d) => d.stockKg >= 29_000 - 1), 'desde mañana no baja del stock de seguridad');
  assert.equal(plan.dias.find((d) => d.fecha === '2026-12-13')?.producirKg, 0, 'no se produce en una parada');
  assert.equal(plan.pedidosKg, 119_000 + 29_000 * 3 + 36_250 * 2);
  assert.equal(plan.semanas.length, 8);
  assert.ok(plan.semanas[0].pedidoKg > 0);
});

test('sin capacidad y sin pedidos: no sugiere nada', () => {
  const plan = calcularPlan({ ...soya, capacidadKg: null }, { liberadoKg: 50_000, enProcesoKg: 0 }, [], HOY, new Set());
  assert.equal(plan.producirKg, 0);
  assert.equal(plan.diasPlanta, null);
  assert.equal(plan.quiebre, null);
});

test('celdas y colores', () => {
  assert.equal(celdaT(-290_000), '−290');
  assert.equal(celdaT(0, true), '–');
  assert.equal(claseStock(0, 29_000), 'bajo');
  assert.equal(claseStock(-1_000, 29_000), 'falta');
  assert.equal(claseStock(29_000, 29_000), 'cubierto');
});
