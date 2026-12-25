import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aprovechamientoTotal, claseSalida, totalJornadas, type Jornada } from '../src/lib/balanceMasa.ts';

const j = (x: Partial<Jornada>): Jornada => ({
  fecha: '2026-01-01', turnos: 1, turnos_por_aprobar: 0, turnos_abiertos: 0, cierre_id: 'x', situacion: 'aprobado', producto_kg: 0, consumo_kg: 0,
  consumo_metodo: 'calculado', consumo_fuente: null, subproducto_kg: 0, descarte_kg: 0, por_clasificar_kg: 0, merma_real_kg: 0, reproceso_kg: 0, diferencia_kg: null,
  comercial_pct: null, extrusion_pct: null, descarte_pct: null, merma_pct: null, aprovechamiento_pct: null, mermas: [], borrador: null, ...x,
});

test('clase de cada salida: la guardada manda; un descarte sin clasificar no se da por pérdida', () => {
  assert.equal(claseSalida({ clasificacion: 'descarte_comercializable', destino: 'descarte' }), 'descarte_comercializable');
  assert.equal(claseSalida({ clasificacion: null, destino: 'descarte' }), 'por_clasificar');
  assert.equal(claseSalida({ destino: 'his_ext' }), 'subproducto_extrusion');
  assert.equal(claseSalida({ destino: 'reproceso' }), 'reproceso');
  assert.equal(claseSalida({ clasificacion: 'otra', destino: 'partido' }), 'subproducto_extrusion');
});

test('totales: la jornada sin cierre no entra en los rendimientos', () => {
  const t = totalJornadas([
    j({ producto_kg: 7000, consumo_kg: 10000, subproducto_kg: 2700, descarte_kg: 250, merma_real_kg: 50 }),
    j({ situacion: 'sin_cierre', cierre_id: null, producto_kg: 9000, consumo_kg: null, subproducto_kg: null, descarte_kg: null }),
  ]);
  assert.equal(t.jornadas, 1); assert.equal(t.sinCierre, 1); assert.equal(t.productoSinCierre, 9000);
  assert.equal(t.comercial, 70); assert.equal(t.aprovechamiento, 97); assert.equal(t.descartePct, 2.5); assert.equal(t.merma, 50);
});

test('sin jornadas cerradas no hay porcentajes', () => {
  assert.equal(totalJornadas([]).comercial, null);
});

test('producto en proceso: los porcentajes van sobre la soya procesada y el aprovechamiento total incluye los descartes', () => {
  const x = j({ producto_kg: 7000, consumo_kg: 10500, procesada_kg: 10000, subproducto_kg: 2700, descarte_kg: 250, merma_real_kg: 50 });
  assert.equal(totalJornadas([x]).comercial, 70); assert.equal(totalJornadas([x]).consumo, 10500);
  assert.equal(aprovechamientoTotal(x), 99.5);
  assert.equal(aprovechamientoTotal({ ...x, procesada_kg: undefined, consumo_kg: 10000 }), 99.5);
  assert.equal(aprovechamientoTotal(j({ producto_kg: 9999, consumo_kg: 10000 })), 99.9, 'no redondea a 100 si algo se perdió');
  assert.equal(aprovechamientoTotal(j({ consumo_kg: null })), null);
});
