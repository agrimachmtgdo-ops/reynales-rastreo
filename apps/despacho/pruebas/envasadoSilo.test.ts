import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { codigoPt, leerCantidad, resultadoEnvasado } from '../src/lib/envasadoSilo.ts';

test('obs. 49: código PT- del lote de silo, con -2, -3 si se repite', () => {
  assert.equal(codigoPt('HIS-261213-01'), 'PT-HIS-261213-01');
  assert.equal(codigoPt('his-261213-01', ['PT-HIS-261213-01']), 'PT-HIS-261213-01-2');
  assert.equal(codigoPt('HIS-261213-01', ['PT-HIS-261213-01', 'pt-his-261213-01-2']), 'PT-HIS-261213-01-3');
  assert.equal(codigoPt('X'.repeat(50)).length, 36);
});

test('lectura de la cantidad', () => {
  assert.equal(leerCantidad('1.200'), 1200);
  assert.equal(leerCantidad(' 20 '), 20);
  assert.equal(leerCantidad('abc'), 0);
  assert.equal(leerCantidad(''), 0);
});

test('conteo a ciegas: el formulario no recibe el saldo del silo', () => {
  const ruta = '../src/app/(panel)/produccion/envasado/';
  const formulario = readFileSync(new URL(`${ruta}FormularioEnvasado.tsx`, import.meta.url), 'utf8');
  const pantalla = readFileSync(new URL(`${ruta}PantallaEnvasado.tsx`, import.meta.url), 'utf8');
  assert.ok(!/saldo_kg|tope/i.test(formulario), 'ni saldo ni tope en el navegador');
  assert.ok(!/select\([^)]*saldo_kg/.test(pantalla) && !/tope_envasado_silo/.test(pantalla), 'la página tampoco los pide');
});

test('el formulario no sugiere cantidades ni llama vacío a un silo sin saldo', () => {
  const ruta = '../src/app/(panel)/produccion/envasado/';
  const [formulario, pantalla, acciones] = ['FormularioEnvasado.tsx', 'PantallaEnvasado.tsx', 'acciones.ts'].map((f) => readFileSync(new URL(ruta + f, import.meta.url), 'utf8'));
  assert.match(formulario!, /useState\(''\);\n  const \[balanza/, 'la cantidad empieza en blanco');
  assert.ok(!/placeholder="[^"]*\d/.test(formulario!.match(/<input name="unidades"[\s\S]*?\/>/)![0]), 'sin número de ejemplo en la cantidad');
  assert.ok(!/'Vacío'/.test(formulario!) && /Sin saldo registrado/.test(formulario!));
  assert.match(pantalla!, /error: errLotes[\s\S]*lecturaFallida=\{!!errLotes\}/, 'un error al leer los lotes se dice');
  assert.ok(!/existencias_silos_harina|veExistenciasSilos/.test(formulario! + pantalla!), 'la consulta de gerencia no se mezcla con el registro');
  assert.ok(!/saldo_silo_kg \?\?/.test(acciones!), 'al registrar no se dice cuánto queda en el silo');
});

test('después de registrar: la diferencia y el aviso a gerencia', () => {
  assert.equal(resultadoEnvasado({ saldo_sistema_kg: 10000, diferencia_kg: null, aviso: null }), '', 'salida parcial: nada que comparar');
  assert.equal(resultadoEnvasado({ saldo_sistema_kg: 10000, diferencia_kg: -1000, aviso: 'x' }), 'El sistema tenía 10.000 kg en el silo: 1000 kg más de lo contado. Gerencia recibe un aviso para revisarlo.'.replace('1000 kg más', `${(1000).toLocaleString('es-BO')} kg más`));
  assert.match(resultadoEnvasado({ saldo_sistema_kg: 9000, diferencia_kg: 1000 }), /menos de lo contado\.$/);
  assert.equal(resultadoEnvasado({ saldo_sistema_kg: 10000, diferencia_kg: -1000, aviso: 'x' }, true), 'Gerencia recibe un aviso para revisarlo.', 'el cierre del silo ya dice la diferencia');
  assert.equal(resultadoEnvasado({}), '', 'base sin la migración');
});
