import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { kilosEnsayo, leerMedida, resumenEnsayos, type Ensayo } from '../src/lib/capacidadSilos.ts';

const ens = (volumen_util_m3: number, densidad_kg_m3: number, mas: Partial<Ensayo> = {}): Ensayo => ({ id: `${volumen_util_m3}${densidad_kg_m3}`, silo_id: 's', ensayado_en: '', responsable: '', volumen_geometrico_m3: 40, volumen_util_m3, altura_util_m: 6, densidad_kg_m3,
  humedad_pct: null, altura_referencia_m: null, peso_referencia_kg: null, evidencia: '', nota: null, anulado_en: null, motivo_anulacion: null, ...mas });

test('los kilos dependen de la densidad: el mismo silo guarda más harina más densa', () => {
  assert.deepEqual([kilosEnsayo(ens(40, 500)), kilosEnsayo(ens(40, 550))], [20000, 22000]);
});

test('la mediana no se mueve por un ensayo malo, y los anulados no cuentan', () => {
  assert.equal(resumenEnsayos([ens(40, 500), ens(40, 510), ens(40, 900)])!.kg, 20400);
  assert.equal(resumenEnsayos([ens(40, 500), ens(40, 510)])!.suficiente, false);
  assert.equal(resumenEnsayos([ens(40, 500, { anulado_en: 'x' })]), null);
});

test('lee medidas con coma o punto y rechaza lo demás', () => {
  assert.deepEqual([leerMedida('3,25'), leerMedida('3.25'), leerMedida(''), leerMedida('3,2,5')], [3.25, 3.25, null, NaN]);
});

test('ni la pantalla ni la migración cambian la capacidad configurada', () => {
  const sql = readFileSync(new URL('../../../supabase/migrations/20280723000100_silos_capacidad_medida.sql', import.meta.url), 'utf8').replace(/--.*$/gm, '');
  assert.doesNotMatch(sql, /update public\.silos\b/);
  const D = '../src/app/(panel)/produccion/silos/capacidad/';
  assert.doesNotMatch(readFileSync(new URL(`${D}acciones.ts`, import.meta.url), 'utf8'), /from\('silos'\)/);
});
