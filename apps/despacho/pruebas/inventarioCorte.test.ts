import { test } from 'node:test';
import assert from 'node:assert/strict';
import { corteCampo, corteTexto, hojasInventario, leerCorte, ordenarCorte, type LoteCorte } from '../src/lib/inventarioCorte.ts';

const lote = (x: Partial<LoteCorte>): LoteCorte => ({ silo: null, nave: null, producto: 'P', clase: 'terminado', presentacion: 'saco_50', lote: 'L', estado: 'liberado', saldo_kg: 100, unidades: 2,
  ultimo_en: '2026-01-02T03:00:00Z', ultimo_tipo: 'produccion', consumo_auto_kg: 0, consumo_manual_kg: 0, ingreso_estimado_kg: 0, por_regularizar: 0, por_regularizar_kg: 0, ...x });

test('el corte se lee y se muestra en hora de La Paz', () => {
  const d = leerCorte('2026-01-01T23:00')!;
  assert.equal(d.toISOString(), '2026-01-02T03:00:00.000Z');
  assert.equal(corteTexto(d), '01/01/2026 23:00');
  assert.equal(corteCampo(d), '2026-01-01T23:00');
  assert.equal(leerCorte('01/01/2026'), null);
});
test('primero lo que se cuenta primero, luego producto terminado y el resto', () => {
  assert.deepEqual(ordenarCorte([lote({ silo: 'AA-9' }), lote({}), lote({ silo: 'EX-01' }), lote({ silo: 'HIS-01' })]).map((x) => x.silo), ['HIS-01', 'EX-01', null, 'AA-9']);
});
test('la hoja por ubicación suma el saldo y cada fila tiene todas sus columnas', () => {
  const h = hojasInventario({ corte: '2026-01-02T03:00:00Z', lotes: [lote({ silo: 'EX-01', saldo_kg: 10.1 }), lote({ silo: 'EX-01', saldo_kg: 20.2 })], turnos: [] }, 'Empresa');
  assert.equal(h[1]!.filas[0]![3], 30.3);
  for (const x of h) for (const f of x.filas) assert.equal(f.length, x.encabezado.length);
});
