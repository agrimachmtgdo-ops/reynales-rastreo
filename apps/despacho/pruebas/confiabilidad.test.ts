import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { estadoFisico, porContar, textoCobertura, type ConteoCorte } from '../src/lib/confiabilidad.ts';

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
