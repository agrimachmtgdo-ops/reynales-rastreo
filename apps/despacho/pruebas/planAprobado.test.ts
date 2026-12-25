import { test } from 'node:test';
import assert from 'node:assert/strict';
import { capacidadConParadas, metaAprobada, repartirPorLinea, resumenCumplimiento, type PlanAprobado } from '../src/lib/planAprobado.ts';
import type { LineaPlan, PlanProducto } from '../src/lib/planProduccion.ts';

const linea = (id: string, kg: number, medida: number | null = null, horas = 24): LineaPlan =>
  ({ linea_id: id, linea: `Línea ${id}`, producto_id: 'harina', horas_dia: horas, nominal_kg_dia: kg, medida_kg_dia: medida });

test('capacidadConParadas: parada de toda la planta por horas baja la capacidad en esa proporción', () => {
  const r = capacidadConParadas(30_000, [linea('a', 30_000)], [{ id: '1', fecha: '2027-01-05', motivo: 'Mant.', horas: 8 }]);
  assert.equal(Math.round(r['2027-01-05']!), 20_000);
});

test('capacidadConParadas: parada de una de dos líneas el día entero quita su parte', () => {
  const r = capacidadConParadas(40_000, [linea('a', 30_000), linea('b', 10_000)],
    [{ id: '1', fecha: '2027-01-05', motivo: 'Mant.', linea_id: 'b' }]);
  assert.equal(Math.round(r['2027-01-05']!), 30_000);
});

test('capacidadConParadas: la línea medida pesa por lo medido; una parada de día entero de planta no se cuenta aquí', () => {
  const r = capacidadConParadas(33_600, [linea('a', 48_000, 33_600)], [
    { id: '1', fecha: '2027-01-05', motivo: 'Feriado' },
    { id: '2', fecha: '2027-01-06', motivo: 'Mant.', linea_id: 'a', horas: 12 },
  ]);
  assert.equal(r['2027-01-05'], undefined, 'la parada de planta todo el día la salta el plan (capacidad 0 por fechasParada)');
  assert.equal(Math.round(r['2027-01-06']!), 16_800);
});

test('capacidadConParadas: sin capacidad no hay nada que bajar', () => {
  assert.deepEqual(capacidadConParadas(null, [], [{ id: '1', fecha: '2027-01-05', motivo: 'x', horas: 4 }]), {});
});

test('metaAprobada: devuelve los kg del día y línea, o null sin plan', () => {
  const plan: PlanAprobado = { id: 'p', version: 2, aprobado_en: '2027-01-01T10:00:00Z', aprobado_por: 'Ana', nota: null, congelado_hasta: '2027-01-04',
    dias: [{ fecha: '2027-01-02', linea_id: 'a', producto_id: 'harina', kg: 25_000, congelado: true }] };
  assert.equal(metaAprobada(plan, '2027-01-02', 'a'), 25_000);
  assert.equal(metaAprobada(plan, '2027-01-03', 'a'), null);
  assert.equal(metaAprobada(null, '2027-01-02', 'a'), null);
});

test('repartirPorLinea: reparte la meta del día por capacidad y avisa del producto sin línea', () => {
  const plan = (id: string, kgs: number[]) => ({
    producto: { producto_id: id, nombre: id },
    horizonte: kgs.map((kg, i) => ({ fecha: `2027-01-0${i + 1}`, producirKg: kg, metaKg: kg })),
  }) as unknown as PlanProducto;
  const r = repartirPorLinea({
    planes: [plan('harina', [40_000, 0]), plan('soya', [10_000])],
    lineas: [linea('a', 30_000), linea('b', 10_000)],
    productos: [{ id: 'harina', base: 'harina' }, { id: 'soya', base: 'soya' }],
  });
  assert.deepEqual(r.sinLinea, ['soya']);
  assert.deepEqual(r.dias.filter((d) => d.fecha === '2027-01-01').map((d) => d.kg), [30_000, 10_000]);
  assert.equal(r.dias.length, 4, 'también guarda los días en 0, para que la meta aprobada sea 0 y no la calculada');
});

test('resumenCumplimiento: % por día, totales solo con días cerrados y por semana', () => {
  const r = resumenCumplimiento({
    dias: [
      { fecha: '2027-01-04', linea_id: 'a', linea: 'Harina', plan_kg: 30_000, real_kg: 27_000 },
      { fecha: '2027-01-05', linea_id: 'a', linea: 'Harina', plan_kg: 30_000, real_kg: 30_000 },
      { fecha: '2027-01-06', linea_id: 'a', linea: 'Harina', plan_kg: 30_000, real_kg: 5_000 },
      { fecha: '2027-01-05', linea_id: 'b', linea: 'Soya', plan_kg: null, real_kg: 4_000 },
    ],
    turnos: [], cambios: [],
  }, '2027-01-06');
  assert.deepEqual(r.fechas, ['2027-01-04', '2027-01-05', '2027-01-06']);
  const a = r.lineas.find((l) => l.linea_id === 'a')!;
  assert.equal(a.dias['2027-01-04']!.pct, 90);
  assert.equal(Math.round(a.pct!), 95, 'hoy (06) no entra al total');
  assert.equal(r.lineas.find((l) => l.linea_id === 'b')!.pct, null, 'producción sin plan no tiene %');
  assert.equal(r.semanas.length, 1);
  assert.equal(r.semanas[0]!.desde, '2027-01-04');
  assert.equal(r.totalRealKg, 61_000);
  assert.equal(r.semanas[0]!.realKg, 61_000);
  assert.equal(r.lineas.find((l) => l.linea_id === 'b')!.realKg, 4_000);
  assert.equal(Math.round(r.totalPct!), 95);
  assert.equal(Math.round(r.semanas[0]!.pct!), 95);
});

test('repartirPorLinea: una línea parada ese día no recibe kg; la otra lleva todo', () => {
  const plan = { producto: { producto_id: 'harina', nombre: 'harina' },
    horizonte: [{ fecha: '2027-01-03', producirKg: 15_000, metaKg: 15_000 }, { fecha: '2027-01-04', producirKg: 20_000, metaKg: 20_000 }] } as unknown as PlanProducto;
  const r = repartirPorLinea({
    planes: [plan], lineas: [linea('a', 15_000), linea('b', 15_000)], productos: [{ id: 'harina', base: 'harina' }],
    paradas: [{ id: '1', fecha: '2027-01-03', motivo: 'Mant.', linea_id: 'a' }, { id: '2', fecha: '2027-01-04', motivo: 'Mant.', linea_id: 'b', horas: 12 }],
  });
  assert.deepEqual(r.dias.filter((d) => d.fecha === '2027-01-03').map((d) => d.kg), [0, 15_000]);
  assert.deepEqual(r.dias.filter((d) => d.fecha === '2027-01-04').map((d) => Math.round(d.kg)), [13_333, 6_667], 'media jornada de B: A lleva 2/3');
});

test('sin meta hay producción y no hay porcentaje; el día abierto queda fuera', () => {
  const r = resumenCumplimiento({ dias: [
    { fecha: '2027-01-03', linea_id: 'a', linea: 'Harina', plan_kg: null, real_kg: 900 },
    { fecha: '2027-01-04', linea_id: 'a', linea: 'Harina', plan_kg: 0, real_kg: 500 },
    { fecha: '2027-01-05', linea_id: 'a', linea: 'Harina', plan_kg: null, real_kg: 250 },
  ], turnos: [], cambios: [] }, '2027-01-05');
  assert.equal(r.totalRealKg, 1400);
  assert.equal(r.totalPct, null);
  assert.deepEqual(r.semanas.map((s) => [s.realKg, s.pct]), [[900, null], [500, null]]);
});
