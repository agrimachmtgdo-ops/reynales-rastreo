import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { estadoFisico, metodosConteo, opcionesConteo, opcionesReconteo, porContar, respaldoPartida, sacosAPesar, textoCerteza, textoCobertura, type ConteoCorte, type OpcionConteo } from '../src/lib/confiabilidad.ts';

test('nunca muestra 100 % mientras quede algo sin comprobar', () => {
  assert.equal(textoCobertura({ teorico_kg: 1000, verificado_kg: 1000, pendientes: 3, pct: 100 }), '99 %');
  assert.equal(textoCobertura({ teorico_kg: 1000, verificado_kg: 999.9, pendientes: 0, pct: 100 }), '99 %');
  assert.equal(textoCobertura({ teorico_kg: 1000, verificado_kg: 1000, pendientes: 0, pct: 100 }), '100 %');
  assert.equal(textoCobertura({ teorico_kg: 1000, verificado_kg: 0, pendientes: 9, pct: 0 }), '0 %');
  assert.equal(textoCobertura({ teorico_kg: 0, verificado_kg: 0, pendientes: 0, pct: null }), 'Sin existencias');
});

test('un cierre en cero no comprueba lo que entró después', () => {
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: null, control: null, dias: null }).texto, 'Nunca se contó');
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: 'x', control: 'cierre', dias: 1 }).clase, 'oro');
  assert.equal(estadoFisico({ teorico_kg: 0, contado_en: 'x', control: 'cierre', dias: 1 }).texto, 'Declarado vacío');
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: 'x', control: 'conteo por aprobar', dias: 1 }).clase, 'oro');
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: 'x', control: 'conteo', dias: 2 }).clase, 'verde');
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: 'x', control: 'a la vista', dias: 2 }).clase, 'oro');
  assert.equal(estadoFisico({ teorico_kg: 5000, contado_en: 'x', control: 'conteo', dias: 9 }).texto, 'Conteo de hace 9 días');
});

test('lo ya contado sale de la lista por contar', () => {
  const v = { conteo: null, anteriores: [], aparte: [], partidas: [{ silo_id: 'a', lote_id: null }, { silo_id: null, lote_id: 'l' }],
    silos: [{ id: 'a', nombre: 'A', detalle: null }, { id: 'b', nombre: 'B', detalle: null }], lotes: [{ id: 'l' }, { id: 'm' }] } as unknown as ConteoCorte;
  assert.deepEqual(porContar(v).silos.map((x) => x.id), ['b']);
  assert.deepEqual(porContar(v).lotes.map((x) => x.id), ['m']);
});

test('la tableta de envasado no muestra el estimado antes de contar', () => {
  const s = readFileSync(new URL('../src/app/planta/Envasar.tsx', import.meta.url), 'utf8');
  assert.doesNotMatch(s, /kg estimados/);
});

const opcion = (tipo: OpcionConteo['tipo'], lote: boolean) => ({ tipo, lote });
test('se pesan diez sacos, o todos si hay menos', () => {
  assert.deepEqual([0, 4, 10, 300, 1.5].map(sacosAPesar), [0, 4, 10, 10, 0]);
});

test('sin medición suficiente el resultado se dice estimado', () => {
  assert.equal(textoCerteza({ resultado: 'fisica', confiabilidad: 'alta' }).clase, 'verde');
  assert.equal(textoCerteza({ resultado: 'estimada', confiabilidad: 'media' }).texto, 'Estimada · media');
  assert.equal(textoCerteza({ resultado: 'estimada', confiabilidad: 'baja' }).clase, 'oro');
});

test('cada cosa se mide a su manera', () => {
  assert.equal(metodosConteo(opcion('sacos', true)).some(([m]) => m === 'altura'), false);
  assert.equal(metodosConteo(opcion('silo', false)).some(([m]) => m === 'muestra'), false);
  assert.equal(metodosConteo(opcion('big_bag', false))[0]?.[1], 'Pesados uno por uno');
  assert.equal(metodosConteo(opcion('big_bag', true), true)[0]?.[1], 'Pesados');
});

test('los big bags siguen abiertos mientras se anotan; lo demás pasa a corregir', () => {
  const v = { partidas: [{ silo_id: 'h', lote_id: null, detalle: { big_bags: 2 } }, { silo_id: 'a', lote_id: null, detalle: {} }], lotes: [],
    silos: [{ id: 'h', nombre: 'H', detalle: null, big_bags: true, estados: false }, { id: 'a', nombre: 'A', detalle: null, big_bags: false, estados: false }] } as unknown as ConteoCorte;
  assert.deepEqual(opcionesConteo(v).map((o) => [o.nombre, o.tipo, o.corregir]), [['H', 'big_bag', false], ['A', 'silo', true]]);
});

test('solo se recuenta lo marcado que nadie volvió a contar', () => {
  const p = { silo_id: 's', lote_id: null, producto: null, presentacion: null, nombre: 'X' };
  const v = { partidas: [{ ...p, id: '1', recontar: true, reconteo: null }, { ...p, id: '2', recontar: true, reconteo: {} }, { ...p, id: '3', recontar: false, reconteo: null }] } as unknown as ConteoCorte;
  assert.deepEqual(opcionesReconteo(v).map((o) => o.valor), ['partida:1']);
});

test('el respaldo aclara que retenidos y reservados ya están dentro', () => {
  const r = respaldoPartida({ contado_kg: 4851, detalle: { sanos: 96, rotos: 2, nominal_kg: 4900, promedio_neto_kg: 49.5, muestras_kg: Array(10).fill(49.6), retenidos: 5, reservados: 10 }, libros_detalle: null });
  assert.deepEqual(r, ['96 sanos y 2 rotos', '49,5 kg por saco (muestra de 10)', '49 kg menos que el nominal', 'Incluye 5 retenidos y 10 reservados']);
  assert.match(respaldoPartida({ contado_kg: 1, detalle: { altura_m: 3.2 }, libros_detalle: null })[0]!, /sin tabla de calibración/);
});
