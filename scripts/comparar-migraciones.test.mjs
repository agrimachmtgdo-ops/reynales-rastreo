// Pruebas de scripts/comparar-migraciones.mjs: node scripts/comparar-migraciones.test.mjs
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { codigoSalida, comparar, informe, leerVersionesAplicadas, nombresRepositorio, principal, versionesRepositorio } from './comparar-migraciones.mjs';
import { campoResumen, nombreProyecto, principal as principalCli } from './leer-cli-supabase.mjs';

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

// --- Formatos REALES de la CLI 3.6.0 (capturados contra un Postgres local desechable el 12-dic-2026) ----------
// Tabla de texto (terminal o archivo, --agent no): cada valor entre comillas invertidas, celdas vacías como ` `.
const cliReal = [
  '',
  '  ',
  '   Local            | Remote           | Time (UTC)            ',
  '  ------------------|------------------|-----------------------',
  '   ` `              | `20251231000100` | `2025-12-31 00:01:00` ',
  '   `20260101000100` | `20260101000100` | `2026-01-01 00:01:00` ',
  '   `20260102000100` | ` `              | `2026-01-02 00:01:00` ',
  '   `20260103000100` | `20260103000100` | `2026-01-03 00:01:00` ',
  '',
].join('\n');
const leidoReal = leerVersionesAplicadas(cliReal);
assert.equal(leidoReal.formato, 'cli');
assert.deepEqual(leidoReal.versiones, ['20251231000100', '20260101000100', '20260103000100'], 'quita las comillas invertidas');
const cliRealVacia = [
  '   Local            | Remote | Time (UTC)            ',
  '  ------------------|--------|-----------------------',
  '   `20260101000100` | ` `    | `2026-01-01 00:01:00` ',
  '   `20260102000100` | ` `    | `2026-01-02 00:01:00` ',
].join('\n');
assert.deepEqual(leerVersionesAplicadas(cliRealVacia).versiones, [], 'base recién creada en el formato real');
// JSON (--output-format json, y lo que imprime la CLI en «modo agente» aunque se pida texto).
const jsonReal = '{"migrations":[{"local":"","remote":"20251231000100","time":"2025-12-31 00:01:00"},{"local":"20260101000100","remote":"20260101000100","time":"2026-01-01 00:01:00"},{"local":"20260102000100","remote":"","time":"2026-01-02 00:01:00"},{"local":"20260103000100","remote":"20260103000100","time":"2026-01-03 00:01:00"}],"message":"Migrations listed","target":{"kind":"db-url","host":"127.0.0.1","port":55432}}\n';
const leidoJson = leerVersionesAplicadas(jsonReal);
assert.equal(leidoJson.formato, 'json');
assert.deepEqual(leidoJson.versiones, ['20251231000100', '20260101000100', '20260103000100']);
assert.equal(leidoJson.locales, 3);
const jsonVacia = '{"migrations":[{"local":"20260101000100","remote":"","time":"2026-01-01 00:01:00"}],"message":"Migrations listed"}';
assert.deepEqual(leerVersionesAplicadas(jsonVacia).versiones, []);
assert.throws(() => leerVersionesAplicadas('{"_tag":"Error","error":{"code":"ProjectRefNotLinkedError","message":"Cannot find project ref. Have you run supabase link?"}}'),
  /La CLI de Supabase respondió con un error: Cannot find project ref/, 'el error de la CLI en JSON se muestra');
assert.throws(() => leerVersionesAplicadas('{"migrations":[{"local":"","remote":"v1"}]}'), /Versión remota que no entiendo/);
assert.throws(() => leerVersionesAplicadas('{"otra":1}'), /no trae la lista «migrations»/);
assert.throws(() => leerVersionesAplicadas('{"migrations":'), /parece JSON pero no se puede leer/);
// Una tabla con filas de la que no sale ninguna versión es un error, no «base vacía».
assert.throws(() => leerVersionesAplicadas('  Local | Remote | Time\n  ---|---|---\n  `` | `` | x\n'), /tiene filas pero no salió ninguna versión/);
assert.throws(() => leerVersionesAplicadas('  Local | Remote | Time\n  ---|---|---\n  «20260101000100» | x | y\n'), /No entiendo la versión local/);

// --- Lo que copia el SQL Editor (markdown) o imprime psql, con la columna name ---------------------------------
const markdown = '| version        | name          |\n| -------------- | ------------- |\n| 20260101000100 | tipos         |\n| 20260102000100 | tablas        |\n';
let md = leerVersionesAplicadas(markdown);
assert.equal(md.formato, 'version');
assert.deepEqual(md.versiones, ['20260101000100', '20260102000100']);
assert.equal(md.nombres.get('20260102000100'), 'tablas');
md = leerVersionesAplicadas('| version |\n| --- |\n| 20260101000100 |\n');
assert.deepEqual(md.versiones, ['20260101000100'], 'markdown con una sola columna');
const psqlNombre = '    version     |  name\n----------------+--------\n 20260101000100 | tipos\n 20260102000100 | tablas\n(2 rows)\n';
assert.deepEqual([...leerVersionesAplicadas(psqlNombre).nombres], [['20260101000100', 'tipos'], ['20260102000100', 'tablas']]);
assert.deepEqual(leerVersionesAplicadas('version,name\n20260101000100,tipos\n').versiones, ['20260101000100'], 'CSV');
assert.deepEqual(leerVersionesAplicadas('version\tname\n20260101000100\ttipos\n').versiones, ['20260101000100'], 'tabuladores');
assert.throws(() => leerVersionesAplicadas('| version |\n| --- |\n| hola |\n'), /No entiendo la versión «hola»/);
assert.throws(() => leerVersionesAplicadas('| version |\n| --- |\n'), /no tiene ninguna fila/);

// --- Migración aplicada con otra versión (mismo nombre): se propone migration repair ----------------------------
const nombresRepo = new Map([['20260101000100', 'tipos'], ['20260102000100', 'tablas'], ['20260103000100', 'vistas'], ['20260104000100', 'tablas']]);
let rn = comparar(['20260101000100', '20261212101010'], REPO, { nombresBase: new Map([['20261212101010', 'vistas']]), nombresRepo });
assert.deepEqual(rn.otraVersion, [{ base: '20261212101010', repositorio: '20260103000100', nombre: 'vistas' }]);
assert.equal(rn.estado, 'desconocidas', 'sigue siendo desconocida: no se aplica nada solo');
assert.match(informe('y', rn), /se llaman igual que una pendiente/);
assert.match(informe('y', rn), /npx --yes supabase@3\.6\.0 migration repair --remote --status reverted 20261212101010/);
assert.match(informe('y', rn), /migration repair --remote --status applied 20260103000100/);
rn = comparar(['20260101000100', '20261212101010'], REPO, { nombresBase: new Map([['20261212101010', 'tablas']]), nombresRepo });
assert.deepEqual(rn.otraVersion, [], 'si el nombre señala a dos pendientes, no se propone nada');
rn = comparar(['20260101000100', '20261212101010', '20261212101011'], REPO, { nombresBase: new Map([['20261212101010', 'vistas'], ['20261212101011', 'vistas']]), nombresRepo });
assert.deepEqual(rn.otraVersion, [], 'si dos desconocidas tienen el mismo nombre, no se propone nada');
rn = comparar(['20260101000100', '20261212101010'], REPO, { nombresRepo });
assert.deepEqual(rn.otraVersion, [], 'sin nombres de la base no se propone nada');
assert.doesNotMatch(informe('y', rn), /migration repair/);
const nombresReales = nombresRepositorio();
assert.equal(nombresReales.get('20261127000100'), 'extensiones_y_tipos', 'lee los nombres reales del repositorio');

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

// JSON de la CLI con otra cantidad de migraciones locales: se corrió en otra carpeta.
archivos['json.txt'] = '{"migrations":[{"local":"20260101000100","remote":"20260101000100"}]}';
assert.equal(principal(['json.txt'], opciones), 64);
assert.match(errores.join('\n'), /la CLI listó 1 migraciones locales y el repositorio tiene 4/);
archivos['json4.txt'] = JSON.stringify({ migrations: REPO.map((v, i) => ({ local: v, remote: i < 2 ? v : '' })) });
let guardado = null;
assert.equal(principal(['--resumen=r.json', 'base=json4.txt'], { ...opciones, guardar: (ruta, t) => { guardado = { ruta, t }; } }), 1);
assert.equal(guardado.ruta, 'r.json');
assert.equal(campoResumen(guardado.t, 'base', 'registradas'), 2);
assert.equal(campoResumen(guardado.t, 'base', 'pendientes'), 2);
assert.equal(campoResumen(guardado.t, 'base', 'anteriores'), 0);
assert.equal(campoResumen(guardado.t, 'base', 'desconocidas'), 0);
assert.throws(() => campoResumen(guardado.t, 'otra', 'registradas'), /no trae la base/);
assert.equal(principal(['--otra', 'a.txt'], opciones), 64, 'opción desconocida');
assert.equal(principal(['--resumen=', 'a.txt'], opciones), 64, 'resumen sin archivo');

// --- leer-cli-supabase.mjs: nombre del proyecto ----------------------------------------------------------------
const proyectos = '{"projects":[{"id":"abcdefghijklmnopqrst","ref":"abcdefghijklmnopqrst","name":"reynales-monteagudo","linked":true},{"ref":"zzzzzzzzzzzzzzzzzzzz","name":"Yacuiba"}]}';
assert.equal(nombreProyecto(proyectos, 'abcdefghijklmnopqrst'), 'reynales-monteagudo');
assert.equal(nombreProyecto('[{"id":"abcdefghijklmnopqrst","name":"Vieja"}]', 'abcdefghijklmnopqrst'), 'Vieja', 'lista sin envoltorio');
assert.throws(() => nombreProyecto(proyectos, 'bbbbbbbbbbbbbbbbbbbb'), /no ve ningún proyecto con el identificador/);
assert.throws(() => nombreProyecto('{"_tag":"Error","error":{"message":"Access token not provided."}}', 'x'), /Access token not provided/);
assert.throws(() => nombreProyecto('no es json', 'x'), /no es JSON/);
assert.throws(() => nombreProyecto('{"projects":[{"ref":"abcdefghijklmnopqrst","name":""}]}', 'abcdefghijklmnopqrst'), /no tiene nombre/);
const dichos = [];
assert.equal(principalCli(['proyecto', 'abcdefghijklmnopqrst', 'p.json'], { leer: () => proyectos, escribir: (t) => dichos.push(t), error: () => {} }), 0);
assert.deepEqual(dichos, ['reynales-monteagudo']);
assert.equal(principalCli(['proyecto', 'bbbbbbbbbbbbbbbbbbbb', 'p.json'], { leer: () => proyectos, escribir: () => {}, error: () => {} }), 1);
assert.equal(principalCli([], { escribir: () => {}, error: () => {} }), 64);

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
