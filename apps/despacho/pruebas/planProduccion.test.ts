import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularPlan, celdaT, claseStock, entregaDesde, nombreDia, repartirSinFecha, toneladasLibres } from '../src/lib/planProduccion.ts';

const HOY = '2026-12-02'; // miércoles
const harina = { producto_id: 'h', nombre: 'Harina Integral', capacidadKg: 145_000, diasLiberacion: 3, seguridadKg: 29_000 };
const soya = { producto_id: 's', nombre: 'Soya en grano', capacidadKg: 150_000, diasLiberacion: 1, seguridadKg: 29_000 };

test('repartir en lunes (ya no lo usa el plan): lunes hasta la fecha límite', () => {
  const partes = repartirSinFecha(290_000, HOY, '2027-01-29');
  assert.equal(partes.length, 8);
  assert.equal(partes[0].fecha, '2026-12-07');
  assert.equal(partes[7].fecha, '2027-01-25');
  assert.equal(partes[0].kg, 36_250);
  assert.deepEqual(repartirSinFecha(10_000, HOY, '2026-12-04'), [{ fecha: '2026-12-04', kg: 10_000 }], 'sin lunes antes del plazo: en el plazo, no hoy');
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

test('soya: quiebre mañana, sin fecha en su fecha límite y ningún día bajo el stock de seguridad después', () => {
  const demanda = [
    { producto_id: 's', kg: 119_000, fecha: '2026-12-03' }, { producto_id: 's', kg: 29_000, fecha: '2026-12-05' },
    { producto_id: 's', kg: 29_000, fecha: '2026-12-10' }, { producto_id: 's', kg: 29_000, fecha: '2026-12-12' },
    { producto_id: 's', kg: 290_000, fecha: null, hasta: '2027-01-29' }, { producto_id: 'otro', kg: 1_000, fecha: '2026-12-03' },
  ];
  const plan = calcularPlan(soya, { liberadoKg: 102_000, enProcesoKg: 0 }, demanda, HOY, new Set(['2026-12-13']));
  assert.deepEqual(plan.quiebre, { fecha: '2026-12-03', faltaKg: 17_000 });
  assert.equal(plan.dias[0].producirKg, 46_000);
  assert.equal(plan.sinFechaKg, 290_000);
  assert.equal(plan.dias[5].sinFechaKg, 0, 'ya no se inventan lunes');
  assert.equal(plan.horizonte.find((d) => d.fecha === '2027-01-29')?.sinFechaKg, 290_000, 'cuenta en su fecha límite');
  assert.ok(plan.dias.slice(1).every((d) => d.stockKg >= 29_000 - 1), 'desde mañana no baja del stock de seguridad');
  assert.equal(plan.dias.find((d) => d.fecha === '2026-12-13')?.producirKg, 0, 'no se produce en una parada');
  assert.equal(plan.pedidosKg, 119_000 + 29_000 * 3);
  assert.equal(plan.semanas.length, 8);
  assert.equal(plan.semanas.reduce((t, s) => t + s.pedidoKg, 0), 290_000);
  assert.ok(plan.horizonte.every((d) => d.stockKg >= -1), 'nada sale tarde');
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

// Etapa 3 · toneladas libres a 30 días (harina: 50 t/día, se libera en 1 día, seguridad 29 t).
const harina50 = { producto_id: 'h', nombre: 'Harina Integral', capacidadKg: 50_000, diasLiberacion: 1, seguridadKg: 29_000 };

test('libres: sin stock, produce 29 días que se liberan dentro de los 30', () => {
  const plan = calcularPlan(harina50, { liberadoKg: 0, enProcesoKg: 0 }, [], HOY, new Set());
  const l = toneladasLibres(plan);
  assert.equal(l.libresKg, 50_000 * 29 - 29_000);
  assert.equal(l.faltaDesde, HOY, 'hoy no hay stock de seguridad');
  assert.equal(l.entregaDesde(100_000), '2026-12-05', '3 días de producción cubren 100 t + 29 t');
  assert.equal(plan.aCapacidad?.length, 14 + 8 * 7);
  assert.equal(plan.aCapacidad?.[3]?.stockKg, 150_000);
});

test('libres: una parada resta un día de capacidad', () => {
  const plan = calcularPlan(harina50, { liberadoKg: 0, enProcesoKg: 0 }, [], HOY, new Set(['2026-12-03']));
  assert.equal(toneladasLibres(plan).libresKg, 50_000 * 28 - 29_000);
  assert.equal(plan.aCapacidad?.[2]?.stockKg, 50_000, 'lo de la parada no se libera al día siguiente');
});

test('libres: el pedido atrasado cuenta hoy', () => {
  const plan = calcularPlan(harina50, { liberadoKg: 100_000, enProcesoKg: 5_000 },
    [{ producto_id: 'h', kg: 80_000, fecha: '2026-11-30' }], HOY, new Set());
  const l = toneladasLibres(plan);
  assert.equal(plan.atrasadoKg, 80_000);
  assert.equal(l.libresKg, 100_000 + 5_000 + 50_000 * 29 - 80_000 - 29_000);
  assert.equal(l.faltaDesde, HOY, 'queda 20 t hoy, bajo el stock de seguridad');
  assert.equal(l.entregaDesde(0), '2026-12-03', 'mañana se libera el lote en proceso y lo producido');
});

test('libres: sin capacidad cargada no hay cifra', () => {
  const plan = calcularPlan({ ...harina50, capacidadKg: null }, { liberadoKg: 500_000, enProcesoKg: 0 }, [], HOY, new Set());
  const l = toneladasLibres(plan);
  assert.equal(plan.aCapacidad, null);
  assert.equal(l.libresKg, null);
  assert.equal(l.faltaDesde, null);
  assert.equal(l.entregaDesde(10_000), null);
  assert.deepEqual(l.serie, []);
});

test('libres: pedido mayor a lo libre da 0, la fecha de falta y la entrega después', () => {
  const plan = calcularPlan(harina50, { liberadoKg: 29_000, enProcesoKg: 0 },
    [{ producto_id: 'h', kg: 1_500_000, fecha: '2026-12-12' }], HOY, new Set());
  const l = toneladasLibres(plan);
  assert.equal(l.libresKg, 0);
  assert.equal(l.faltaDesde, '2026-12-12');
  assert.equal(l.entregaDesde(0), '2027-01-01');
  assert.equal(l.entregaDesde(100_000), '2027-01-03');
  assert.equal(entregaDesde(l, 100_000), '2027-01-03', 'el resumen sin funciones da lo mismo');
  assert.equal(entregaDesde(l, 1e12), null, 'fuera del horizonte: sin fecha');
});
