import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularPlan, toneladasLibres, type LineaPlan } from '../src/lib/planProduccion.ts';
import { coberturaMateriaPrima } from '../src/lib/planMateriaPrima.ts';
import type { PlanAprobado } from '../src/lib/planAprobado.ts';
import { evaluarRespaldo, textoEntrega, textoLibres, pideMasDeLoLibre, type LibresProducto } from '../src/lib/libres.ts';

const hoy = '2027-02-01', manana = '2027-02-02';
const linea: LineaPlan = { linea_id: 'a', linea: 'Línea A', producto_id: 'p', horas_dia: 8,
  nominal_kg_dia: 1600, medida_kg_dia: 800, materia_prima_id: 'm', rendimiento_plan_pct: 80 };
const medida = { linea_id: 'a', linea: 'A', producto_id: 'p', turnos: 10, kg_producidos: 8000,
  horas_efectivas: 80, kg_h_medido: 100, capacidad_kg_h: 200, medida: true };
const aprobado: PlanAprobado = { id: 'v', version: 1, aprobado_en: hoy, aprobado_por: null, nota: null,
  congelado_hasta: manana, dias: [hoy, manana].map(fecha =>
    ({ fecha, linea_id: 'a', producto_id: 'p', kg: fecha === hoy ? 800 : 0, congelado: true })) };
const base = (id: string) => id;
function caso(ya = 0, proceso = 0, materia = 5000) {
  const p = calcularPlan({ producto_id: 'p', nombre: 'P', capacidadKg: 800, diasLiberacion: 1,
    seguridadKg: 0, fijo: { [hoy]: 800, [manana]: 0 } },
    { liberadoKg: 0, producidoHoyKg: ya, enProcesoKg: proceso }, [], hoy, new Set());
  const mp = coberturaMateriaPrima({ hoy, planes: [p], lineas: [linea], baseDe: base, nombreDe: base,
    materias: [{ producto_id: 'm', estado: 'liberado', kg: materia }], arribos: [] });
  const respaldo = evaluarRespaldo(p, [linea], [medida], aprobado, [], mp, base);
  const l: LibresProducto = { ...toneladasLibres(p), nombre: 'P', producto_id: 'p', sinMedir: false, respaldo };
  return { p, mp, l, respaldo };
}

test('una meta congelada se proyecta después del plazo de liberación y exige validar Calidad', () => {
  const { l } = caso();
  assert.match(textoEntrega(l, 500)!, /previsto en el plan desde el 02\/02\/2027/);
  assert.match(textoEntrega(l, 500)!, /Calidad/);
  assert.equal(pideMasDeLoLibre(l, 500, hoy), true);
  assert.equal(pideMasDeLoLibre(l, 500, manana), false);
  assert.match(textoEntrega(l, 900)!, /fuera de las metas/);
});

test('sin aprobación ni medición no se confirma aunque la capacidad alcance', () => {
  const { p, mp, l } = caso();
  l.respaldo = evaluarRespaldo(p, [linea], [], null, [], mp, base);
  const texto = textoLibres(l, 100, manana);
  assert.match(texto, /sin plan aprobado/);
  assert.match(texto, /capacidad sin medir/);
  assert.match(texto, /por validar/);
  assert.doesNotMatch(texto, /listo para|previsto en el plan/);
});

test('una parada parcial y una línea adicional sin meta se detectan sin modificar el plan', () => {
  const { p, mp } = caso();
  const r = evaluarRespaldo(p, [linea], [medida], aprobado, [{ fecha: hoy, motivo: 'Prueba', linea_id: 'a', horas: 4 }], mp, base);
  assert.match(r.motivos.join(), /capacidad de línea/);
  assert.equal(evaluarRespaldo(p, [linea, { ...linea, linea_id: 'b' }], [medida], aprobado, [], mp, base).hasta, null);
  assert.equal(aprobado.dias[0]!.kg, 800);
});

test('el turno en curso no se suma dos veces ni se libera automáticamente', () => {
  const { respaldo } = caso(350, 350);
  assert.equal(respaldo.serie[1]!.stockKg, 450);
  assert.match(respaldo.motivos.join(), /pendiente de liberación/);
});

test('faltante y tope de materia prima prevalecen sobre la capacidad', () => {
  const { l, respaldo } = caso(0, 0, 0);
  assert.match(respaldo.motivos.join(), /falta materia prima/);
  l.limitaMateriaPrima = true;
  l.libresKg = 0;
  assert.match(textoLibres(l, 100, manana), /sin cobertura/);
  assert.doesNotMatch(textoEntrega(l, 100)!, /desde el 02\/02/);
});
