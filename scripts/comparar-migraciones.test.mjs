// Pruebas de scripts/comparar-migraciones.mjs: node scripts/comparar-migraciones.test.mjs
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { codigoSalida, comparar, informe, leerVersionesAplicadas, principal, versionesRepositorio } from './comparar-migraciones.mjs';

const AQUI = dirname(fileURLToPath(import.meta.url));
const REPO = ['20260101000100', '20260102000100', '20260103000100', '20260104000100'];

// --- Versiones del repositorio ---------------------------------------------------------------------------------
const reales = versionesRepositorio();
assert.ok(reales.length > 100, 'lee las migraciones reales del repositorio');
assert.deepEqual(reales, [...reales].sort(), 'en orden');
assert.ok(reales.every((v) => /^\d{14}$/.test(v)), 'solo versiones de 14 dígitos');

// --- Lectura: lista simple, nombres de archivo, salida de psql --------------------------------------------------
assert.deepEqual(leerVersionesAplicadas('20260102000100\n20260101000100\n\n').versiones, ['20260101000100', '20260102000100']);
assert.deepEqual(leerVersionesAplicadas('20260101000100_tipos.sql\r\n20260102000100_tablas.sql').versiones, ['20260101000100', '20260102000100']);
assert.deepEqual(
  leerVersionesAplicadas(' version\n----------------\n 20260101000100\n 20260102000100\n(2 rows)\n').versiones,
  ['20260101000100', '20260102000100'], 'acepta lo que imprime psql');
assert.deepEqual(leerVersionesAplicadas('# Yacuiba\n20260101000100\n').versiones, ['20260101000100'], 'ignora comentarios');
assert.throws(() => leerVersionesAplicadas(''), /No encontré ninguna versión/);
assert.throws(() => leerVersionesAplicadas('hola mundo'), /No entiendo la línea/);

// --- Lectura: salida de «supabase migration list» (usa la columna Remote) --------------------------------------
const cli = `
Connecting to remote database...


   Local          | Remote         | Time (UTC)
  ----------------|----------------|---------------------
   20260101000100 | 20260101000100 | 2026-01-01 00:01:00
   20260102000100 | 20260102000100 | 2026-01-02 00:01:00
   20260103000100 |                | 2026-01-03 00:01:00
                  | 20251231000100 | 2025-12-31 00:01:00
`;
const leido = leerVersionesAplicadas(cli);
assert.equal(leido.formato, 'cli');
assert.deepEqual(leido.versiones, ['20251231000100', '20260101000100', '20260102000100']);
const vacia = leerVersionesAplicadas('   Local          | Remote         | Time (UTC)\n  ---|---|---\n   20260101000100 |                | x\n');
assert.deepEqual(vacia.versiones, [], 'una base recién creada no tiene ninguna aplicada');

// --- Comparación --------------------------------------------------------------------------------------------------
let r = comparar(REPO, REPO);
assert.equal(r.estado, 'al_dia');
assert.equal(codigoSalida([r]), 0);
assert.match(informe('yacuiba', r), /✔ yacuiba: al día \(4 de 4/);

r = comparar(REPO.slice(0, 2), REPO);
assert.equal(r.estado, 'atrasada');
assert.deepEqual(r.pendientes, ['20260103000100', '20260104000100']);
assert.deepEqual(r.anteriores, [], 'las que faltan son posteriores a la última');
assert.equal(codigoSalida([r]), 1);
assert.match(informe('monteagudo', r), /quedó atrás\. Le faltan 2 de 4/);
assert.doesNotMatch(informe('monteagudo', r), /anteriores/);

r = comparar(['20260101000100', '20260102000100', '20260104000100'], REPO);
assert.deepEqual(r.anteriores, ['20260103000100'], 'falta una con fecha anterior a la última aplicada');
assert.match(informe('b', r), /anteriores a la última que tiene la base \(20260104000100\)/);
assert.match(informe('b', r), /--incluir-anteriores/);

r = comparar([...REPO, '20260105000100'], REPO);
assert.equal(r.estado, 'desconocidas');
assert.deepEqual(r.desconocidas, ['20260105000100']);
assert.equal(codigoSalida([r]), 2);
assert.match(informe('c', r), /que el repositorio no conoce: 20260105000100/);

r = comparar(['20250101000100', REPO[0]], REPO);
assert.equal(codigoSalida([r]), 3, 'atrasada y con desconocidas');

r = comparar([], REPO);
assert.equal(r.pendientes.length, 4, 'base vacía: le faltan todas');
assert.deepEqual(r.anteriores, []);

// Varias bases: basta una atrasada para avisar.
assert.equal(codigoSalida([comparar(REPO, REPO), comparar(REPO.slice(0, 1), REPO)]), 1);

// Lista larga: se resume.
const muchas = Array.from({ length: 15 }, (_, i) => `202601${String(i + 10).padStart(2, '0')}000100`);
assert.match(informe('d', comparar([], muchas)), /y 5 más/);

// --- principal() sin tocar archivos -------------------------------------------------------------------------------
const salida = [];
const errores = [];
const archivos = { 'a.txt': REPO.join('\n'), 'b.txt': REPO.slice(0, 3).join('\n'), 'mal.txt': 'no sé' };
const opciones = { leer: (ruta) => { if (!(ruta in archivos)) throw new Error('no existe'); return archivos[ruta]; }, repositorio: REPO, escribir: (t) => salida.push(t), error: (t) => errores.push(t) };
assert.equal(principal(['yacuiba=a.txt', 'monteagudo=b.txt'], opciones), 1);
assert.match(salida.join('\n'), /✔ yacuiba: al día/);
assert.match(salida.join('\n'), /⚠ monteagudo: quedó atrás\. Le faltan 1 de 4 migraciones del repositorio: 20260104000100/);
assert.equal(principal([], opciones), 64, 'sin archivos: uso incorrecto');
assert.equal(principal(['mal.txt'], opciones), 64, 'archivo que no se entiende');
assert.equal(principal(['falta.txt'], opciones), 64, 'archivo que no existe');
assert.match(errores.join('\n'), /No pude leer «falta\.txt»/);
assert.equal(principal(['a.txt'], { ...opciones, repositorio: [] }), 64, 'sin migraciones en el repositorio');

// --- Por la línea de comandos, contra las migraciones reales -------------------------------------------------------
const tmp = mkdtempSync(join(tmpdir(), 'comparar-'));
try {
  const todas = join(tmp, 'todas.txt');
  writeFileSync(todas, reales.join('\n'));
  const atras = join(tmp, 'atras.txt');
  writeFileSync(atras, reales.slice(0, -2).join('\n'));
  const correr = (...args) => spawnSync(process.execPath, [join(AQUI, 'comparar-migraciones.mjs'), ...args], { encoding: 'utf8' });

  let p = correr(`yacuiba=${todas}`);
  assert.equal(p.status, 0, p.stderr);
  assert.match(p.stdout, new RegExp(`yacuiba: al día \\(${reales.length} de ${reales.length}`));

  p = correr(`yacuiba=${todas}`, `monteagudo=${atras}`);
  assert.equal(p.status, 1);
  assert.match(p.stdout, /monteagudo: quedó atrás\. Le faltan 2 de/);

  p = spawnSync(process.execPath, [join(AQUI, 'comparar-migraciones.mjs'), '-'], { encoding: 'utf8', input: `${reales.join('\n')}\n29991231000100\n` });
  assert.equal(p.status, 2, 'lee de la entrada estándar');
  assert.match(p.stdout, /base: tiene 1 migración\(es\) que el repositorio no conoce: 29991231000100/);

  p = correr();
  assert.equal(p.status, 64);
} finally {
  rmSync(tmp, { recursive: true, force: true });
}

console.log('ok - comparar-migraciones');
