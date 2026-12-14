import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularPlan, sumarDias, toneladasLibres, type LineaPlan } from '../src/lib/planProduccion.ts';
import { coberturaMateriaPrima, planPorClase, rendimientoLinea } from '../src/lib/planMateriaPrima.ts';

const HOY = '2027-01-04';
const base = { producto_id: 'h', nombre: 'Harina', capacidadKg: 30_000, diasLiberacion: 1, seguridadKg: 0 };
const d = (n: number) => sumarDias(HOY, n);
const suma = (xs: number[]) => xs.reduce((a, b) => a + b, 0);

test('plan nivelado: reparte parejo desde hoy el ritmo más bajo que llega a todo', () => {
  const demanda = [{ producto_id: 'h', kg: 100_000, fecha: d(20) }];
  const tarde = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, demanda, HOY, new Set());
  assert.deepEqual(tarde.horizonte.slice(15, 20).map((x) => x.producirKg), [0, 10_000, 30_000, 30_000, 30_000], 'lo más tarde posible');
  const niv = calcularPlan({ ...base, nivelado: true }, { liberadoKg: 0, enProcesoKg: 0 }, demanda, HOY, new Set());
  assert.equal(niv.ritmoNiveladoKg, 5_000);
  assert.ok(niv.horizonte.slice(0, 20).every((x) => x.producirKg === 5_000));
  assert.equal(suma(niv.horizonte.map((x) => x.producirKg)), 100_000, 'no produce de más');
  assert.equal(niv.tardeKg, 0);
  assert.equal(tarde.ritmoNiveladoKg, null);
});

test('plan nivelado: un pedido temprano sube el ritmo; nunca atrasa', () => {
  const demanda = [{ producto_id: 'h', kg: 60_000, fecha: d(4) }, { producto_id: 'h', kg: 60_000, fecha: d(30) }];
  const niv = calcularPlan({ ...base, nivelado: true }, { liberadoKg: 0, enProcesoKg: 0 }, demanda, HOY, new Set());
  assert.equal(niv.ritmoNiveladoKg, 15_000, '60 t en 4 días');
  assert.equal(niv.tardeKg, 0);
  assert.ok(niv.horizonte.every((x) => x.stockKg >= -0.5));
});

test('plan nivelado: no toca los días congelados del plan aprobado ni produce en paradas', () => {
  const demanda = [{ producto_id: 'h', kg: 100_000, fecha: d(10) }];
  const fijo = { [d(0)]: 20_000, [d(1)]: 0 };
  const niv = calcularPlan({ ...base, nivelado: true, fijo }, { liberadoKg: 0, enProcesoKg: 0 }, demanda, HOY, new Set([d(3)]));
  assert.equal(niv.horizonte[0]!.producirKg, 20_000);
  assert.equal(niv.horizonte[1]!.producirKg, 0);
  assert.equal(niv.horizonte[3]!.producirKg, 0, 'parada');
  assert.equal(niv.tardeKg, 0);
});

test('lote mínimo: el día chico se junta con uno anterior o sube al mínimo', () => {
  const demanda = [{ producto_id: 'h', kg: 70_000, fecha: d(10) }];
  const conLote = calcularPlan({ ...base, loteMinimoKg: 15_000 }, { liberadoKg: 0, enProcesoKg: 0 }, demanda, HOY, new Set());
  const dias = conLote.horizonte.map((x) => x.producirKg).filter((x) => x > 0);
  assert.ok(dias.every((x) => x >= 15_000), `todos los días con producción llegan al mínimo: ${dias.join(', ')}`);
  assert.equal(conLote.extraPorLoteKg, 0, 'el día de 10 t toma 5 t del día siguiente, que hacía 30 t: no agrega kilos');
  assert.equal(suma(dias), 70_000);
  const chico = calcularPlan({ ...base, loteMinimoKg: 15_000 }, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 10_000, fecha: d(10) }], HOY, new Set());
  assert.equal(chico.extraPorLoteKg, 5_000, 'sin otro día de donde tomar, sube al mínimo');
  const niv = calcularPlan({ ...base, nivelado: true, loteMinimoKg: 15_000 }, { liberadoKg: 0, enProcesoKg: 0 },
    [{ producto_id: 'h', kg: 50_000, fecha: d(10) }], HOY, new Set());
  const n = niv.horizonte.map((x) => x.producirKg).filter((x) => x > 0);
  assert.ok(n.every((x) => x >= 15_000), `nivelado con lote mínimo: ${n.join(', ')}`);
  assert.equal(suma(n), 50_000 + niv.extraPorLoteKg);
  assert.equal(niv.tardeKg, 0);
});

test('rendimientoLinea: el cargado, si no el medio del rango, si no sin dato', () => {
  assert.deepEqual(rendimientoLinea({ rendimiento_plan_pct: 92, rendimiento_min_pct: 85, rendimiento_max_pct: 98 }), { pct: 92, fuente: 'cargado' });
  assert.deepEqual(rendimientoLinea({ rendimiento_plan_pct: null, rendimiento_min_pct: 85, rendimiento_max_pct: 98 }), { pct: 91.5, fuente: 'rango' });
  assert.deepEqual(rendimientoLinea({}), { pct: null, fuente: 'sin dato' });
});

const linea = (id: string, producto: string, mp: string | null, extra: Partial<LineaPlan> = {}): LineaPlan =>
  ({ linea_id: id, linea: `Línea ${id}`, producto_id: producto, horas_dia: 24, nominal_kg_dia: 30_000, medida_kg_dia: null, materia_prima_id: mp, ...extra });

test('materia prima: consumo por rendimiento, en análisis desde mañana, arribos en su fecha y faltante', () => {
  const plan = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 270_000, fecha: d(10) }], HOY, new Set());
  // Lo más tarde posible: 30 t/día los días 1 a 9.
  const r = coberturaMateriaPrima({
    hoy: HOY, planes: [plan], lineas: [linea('a', 'h', 'grano', { rendimiento_plan_pct: 90 })], baseDe: (x) => x, nombreDe: (x) => x,
    materias: [{ producto_id: 'grano', estado: 'liberado', kg: 100_000 }, { producto_id: 'grano', estado: 'en_analisis', kg: 50_000 }],
    arribos: [{ id: '1', producto_id: 'grano', fecha: d(6), kg: 100_000 }, { id: '2', producto_id: 'grano', fecha: d(-2), kg: 99_000 }],
  });
  const m = r.materias[0]!;
  assert.equal(Math.round(m.dias[1]!.consumoKg), 33_333, '30 t ÷ 90 %');
  assert.equal(m.dias[1]!.entradaKg, 50_000, 'lo en análisis entra mañana');
  assert.equal(m.dias[6]!.entradaKg, 100_000);
  assert.equal(m.atrasados.length, 1, 'el arribo vencido no se cuenta');
  // 100 + 50 − 33,3 × 4 = 16,7 al día 4; día 5 falta 16,7; día 6 entran 100 t; al día 9 faltan 50 t.
  assert.equal(m.faltaDesde, d(5));
  assert.equal(m.diasCobertura, 5);
  assert.ok(Math.abs(m.faltaKg - 50_000) < 2, `mayor faltante ${m.faltaKg}`);
  assert.deepEqual(r.lineasSinMP, []);
});

test('materia prima: el rechazo de una línea suma a la materia prima de la línea que lo aprovecha', () => {
  const soya = { ...base, producto_id: 's', nombre: 'Soya' };
  const planS = calcularPlan(soya, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 's', kg: 30_000, fecha: d(2) }], HOY, new Set());
  const planH = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, [], HOY, new Set());
  const r = coberturaMateriaPrima({
    hoy: HOY, planes: [planS, planH],
    lineas: [linea('s', 's', 'blanco', { rendimiento_plan_pct: 80, rechazo_pct: 10, rechazo_a_linea_id: 'h' }), linea('h', 'h', 'industria')],
    baseDe: (x) => x, nombreDe: (x) => x, materias: [{ producto_id: 'blanco', estado: 'liberado', kg: 100_000 }], arribos: [],
  });
  const industria = r.materias.find((m) => m.productoId === 'industria')!;
  // 30 t de soya ÷ 80 % = 37,5 t de grano; 10 % = 3,75 t de rechazo para la harina.
  assert.equal(Math.round(suma(industria.dias.map((x) => x.rechazoKg))), 3_750);
  assert.equal(Math.round(industria.dias.at(-1)!.stockKg), 3_750);
});

test('tope de libres por materia prima y línea sin materia prima', () => {
  const plan = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 90_000, fecha: d(10) }], HOY, new Set());
  const r = coberturaMateriaPrima({
    hoy: HOY, planes: [plan], lineas: [linea('a', 'h', 'grano', { rendimiento_plan_pct: 90 })], baseDe: (x) => x, nombreDe: (x) => x,
    materias: [{ producto_id: 'grano', estado: 'liberado', kg: 200_000 }], arribos: [],
  });
  // Consume 100 t de grano; sobran 100 t × 90 % = 90 t de harina.
  assert.equal(Math.round(r.topePorProducto.h!), 90_000);
  const libres = toneladasLibres(plan, 30, r.topePorProducto.h!);
  assert.ok(libres.libresKg! <= 90_000 + 1);
  const sin = coberturaMateriaPrima({ hoy: HOY, planes: [plan], lineas: [linea('a', 'h', null)], baseDe: (x) => x, nombreDe: (x) => x, materias: [], arribos: [] });
  assert.deepEqual(sin.lineasSinMP, ['Línea a']);
  assert.equal(sin.topePorProducto.h, undefined, 'sin materia prima cargada no hay tope');
});

test('plan por clase: reparte lo sugerido según lo producido en 60 días y marca la clase que no alcanza', () => {
  const soya = { ...base, producto_id: 's', nombre: 'Soya en grano' };
  const plan = calcularPlan(soya, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 's', kg: 100_000, fecha: d(5) }], HOY, new Set());
  const r = planPorClase({
    hoy: HOY, planes: [plan],
    productos: [{ id: 's', nombre: 'Soya en grano', producto_base_id: null }, { id: 'c1', nombre: 'C-1', producto_base_id: 's' }, { id: 'c2', nombre: 'C-2', producto_base_id: 's' }],
    existencias: [{ producto_id: 'c1', estado: 'liberado', kg: 10_000 }],
    demanda: [{ producto_id: 'c2', fecha: d(3), hasta: null, kg: 40_000 }, { producto_id: 's', fecha: d(5), hasta: null, kg: 60_000 }],
    producido: [{ producto_id: 'c1', kg: 75_000 }, { producto_id: 'c2', kg: 25_000 }],
  });
  const c = r[0]!;
  assert.equal(c.pedidosSinClaseKg, 60_000);
  const c1 = c.clases.find((k) => k.nombre === 'C-1')!;
  const c2 = c.clases.find((k) => k.nombre === 'C-2')!;
  assert.equal(c1.participacion, 0.75);
  assert.equal(Math.round(c2.esperadoKg), Math.round(c.producirKg * 0.25));
  assert.ok(c2.saldoKg < 0, 'C-2: se piden 40 t y del grano sale una cuarta parte');
  // Los 60 t pedidos sin clase también salen de alguna clase: 45 t de C-1 y 15 t de C-2.
  assert.equal(c1.pedidosBaseKg, 45_000);
  assert.equal(c2.pedidosBaseKg, 15_000);
  assert.ok(Math.abs(c1.saldoKg - (c1.liberadoKg + c1.enProcesoKg + c1.esperadoKg - c1.pedidosKg - 45_000)) < 1);
});

test('Prueba de especialistas: lote mínimo cuenta lo producido hoy y avisa si pasa la capacidad', () => {
  const demanda = [{ producto_id: 'h', kg: 5_000, fecha: d(1) }];
  const conHoy = calcularPlan({ ...base, loteMinimoKg: 15_000 }, { liberadoKg: 0, enProcesoKg: 0, producidoHoyKg: 12_000 }, demanda, HOY, new Set());
  assert.equal(conHoy.horizonte[0]!.producirKg, 5_000, '5 t más las 12 t de hoy pasan el mínimo');
  assert.equal(conHoy.extraPorLoteKg, 0);
  assert.equal(conHoy.loteMayorQueCapacidad, false);
  const grande = calcularPlan({ ...base, loteMinimoKg: 40_000 }, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 10_000, fecha: d(10) }], HOY, new Set());
  assert.equal(grande.loteMayorQueCapacidad, true, 'un lote de 40 t no cabe en 30 t por día');
  assert.equal(grande.extraPorLoteKg, 0, 'no inventa kilos que no se pueden hacer');
});

test('Prueba de especialistas: rechazo sin rendimiento no crea materia prima', () => {
  const soya = { ...base, producto_id: 's', nombre: 'Soya' };
  const planS = calcularPlan(soya, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 's', kg: 27_000, fecha: d(2) }], HOY, new Set());
  const planH = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, [], HOY, new Set());
  const r = coberturaMateriaPrima({
    hoy: HOY, planes: [planS, planH],
    lineas: [linea('s', 's', 'blanco', { rechazo_pct: 10, rechazo_a_linea_id: 'h' }), linea('h', 'h', 'industria')],
    baseDe: (x) => x, nombreDe: (x) => x, materias: [{ producto_id: 'blanco', estado: 'liberado', kg: 100_000 }], arribos: [],
  });
  const blanco = r.materias.find((m) => m.productoId === 'blanco')!;
  const industria = r.materias.find((m) => m.productoId === 'industria')!;
  const consumo = suma(blanco.dias.map((x) => x.consumoKg));
  const rechazo = suma(industria.dias.map((x) => x.rechazoKg));
  // 27 t de producto con 90 % de rendimiento: entran 30 t, 3 t van de rechazo. Lo que sale no pasa lo que entra.
  assert.equal(Math.round(consumo), 30_000);
  assert.ok(27_000 + rechazo <= consumo + 1, `producto ${27_000} + rechazo ${rechazo} ≤ entrada ${consumo}`);
  assert.deepEqual(r.rechazoSinDestino, []);
  const sinDestino = coberturaMateriaPrima({
    hoy: HOY, planes: [planS, planH],
    lineas: [linea('s', 's', 'blanco', { rendimiento_plan_pct: 85, rechazo_pct: 10, rechazo_a_linea_id: 'h' }), linea('h', 'h', null)],
    baseDe: (x) => x, nombreDe: (x) => x, materias: [{ producto_id: 'blanco', estado: 'liberado', kg: 100_000 }], arribos: [],
  });
  assert.deepEqual(sinDestino.rechazoSinDestino, ['Línea s'], 'avisa que ese rechazo no se cuenta');
});

test('Prueba de especialistas: materia prima compartida y faltante en el tope', () => {
  const soya = { ...base, producto_id: 's', nombre: 'Soya' };
  const planH = calcularPlan(base, { liberadoKg: 0, enProcesoKg: 0 }, [{ producto_id: 'h', kg: 90_000, fecha: d(10) }], HOY, new Set());
  const planS = calcularPlan(soya, { liberadoKg: 0, enProcesoKg: 0 }, [], HOY, new Set());
  const r = coberturaMateriaPrima({
    hoy: HOY, planes: [planH, planS],
    lineas: [linea('h', 'h', 'grano', { rendimiento_plan_pct: 90 }), linea('s', 's', 'grano', { rendimiento_plan_pct: 90 })],
    baseDe: (x) => x, nombreDe: (x) => x, materias: [{ producto_id: 'grano', estado: 'liberado', kg: 200_000 }], arribos: [],
  });
  // Sobran 100 t de grano. La soya no consume en esos días: antes su tope era 0; ahora puede usar todo lo que sobra.
  assert.equal(Math.round(r.topePorProducto.s!), 90_000);
  assert.ok(r.topeCompartido.includes('Soya') && r.topeCompartido.includes('Harina'));
  // Falta grano los primeros días aunque después llega un arribo: el faltante baja el tope.
  const falta = coberturaMateriaPrima({
    hoy: HOY, planes: [planH], lineas: [linea('h', 'h', 'grano', { rendimiento_plan_pct: 90 })], baseDe: (x) => x, nombreDe: (x) => x,
    materias: [{ producto_id: 'grano', estado: 'liberado', kg: 50_000 }], arribos: [{ id: '1', producto_id: 'grano', fecha: d(12), kg: 150_000 }],
  });
  const sinFalta = coberturaMateriaPrima({
    hoy: HOY, planes: [planH], lineas: [linea('h', 'h', 'grano', { rendimiento_plan_pct: 90 })], baseDe: (x) => x, nombreDe: (x) => x,
    materias: [{ producto_id: 'grano', estado: 'liberado', kg: 200_000 }], arribos: [],
  });
  assert.ok(falta.materias[0]!.faltaKg > 0);
  assert.ok(falta.topePorProducto.h! < sinFalta.topePorProducto.h! - 1, `con faltante ${falta.topePorProducto.h} < ${sinFalta.topePorProducto.h}`);
});
