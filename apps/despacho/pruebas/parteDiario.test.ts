import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cambiosDespues, cumplimiento, disponibilidad, toneladasTexto } from '../src/lib/parteDiario.ts';
import type { Balance } from '../src/lib/balance.ts';

const linea = (id: string, extra: Partial<Balance> = {}) => ({
  linea_id: id, linea: id === 'h' ? 'Harina integral' : 'Soya para leche',
  entradas: { soya_kg: 1000, aditivos_kg: 0, subproducto_kg: 0, total_kg: 1000, humedad_pct: 13 },
  envasado_kg: 900, transferido_kg: 0, merma_kg: 50, merma_estimada_kg: 0, diferencia_kg: 50, ...extra,
}) as Balance;

test('disponibilidad sobre 8 horas por turno', () => {
  assert.equal(disponibilidad(40, 3), 97.2);
  assert.equal(disponibilidad(0, 1), 100);
  assert.equal(disponibilidad(10, 0), null);
});

test('cambió después de aprobar: solo las líneas con cifras distintas', () => {
  const copia = [linea('h'), linea('l')];
  assert.deepEqual(cambiosDespues(copia, [linea('h'), linea('l')]), []);
  assert.deepEqual(cambiosDespues(copia, [linea('h', { merma_kg: 20 }), linea('l')]), ['Harina integral']);
  assert.deepEqual(cambiosDespues(copia, [linea('h')]), ['Soya para leche']);
});

test('cumplimiento de la meta y toneladas', () => {
  assert.equal(cumplimiento(80000, 84000), 95);
  assert.equal(cumplimiento(80000, 0), null);
  assert.equal(cumplimiento(80000, null), null);
  assert.equal(toneladasTexto(80000), '80,0 t');
});
