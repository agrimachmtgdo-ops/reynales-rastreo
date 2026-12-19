// Pruebas del control «Números de migración»: node --test scripts/controles/control-migraciones.test.mjs
import { strict as assert } from 'node:assert';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, renameSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { leerBase } from './comun.mjs';
import { FORMATO, controlar, revisarCambios, revisarNombres } from './control-migraciones.mjs';

const sinExcepciones = { formato: new Set(), version_repetida: new Set() };

test('formato del nombre', () => {
  assert.ok(FORMATO.test('20280101000100_venta_local_vl1.sql'));
  for (const malo of ['2028010100010_corto.sql', '20280101000100-guion.sql', '20280101000100_Mayuscula.sql', '20280101000100_x.SQL', '20280101000100_.sql', '20280101000100_con espacio.sql']) {
    assert.equal(FORMATO.test(malo), false, malo);
  }
  const p = revisarNombres(['20280101000100_bien.sql', '20280101000200_Mal.sql'], sinExcepciones);
  assert.equal(p.length, 1);
  assert.match(p[0], /20280101000200_Mal\.sql.*formato/);
});

test('número repetido', () => {
  const p = revisarNombres(['20280101000100_uno.sql', '20280101000100_dos.sql', '20280101000200_tres.sql'], sinExcepciones);
  assert.equal(p.length, 1);
  assert.match(p[0], /20280101000100 está repetido.*_uno\.sql.*_dos\.sql/);
});

test('las excepciones del historial no fallan, pero un problema nuevo sí', () => {
  const exc = { formato: new Set(['20260101000100_Viejo.sql']), version_repetida: new Set(['20260101000200_a.sql', '20260101000200_b.sql']) };
  assert.deepEqual(revisarNombres(['20260101000100_Viejo.sql', '20260101000200_a.sql', '20260101000200_b.sql'], exc), []);
  // Un tercer archivo con el mismo número ya no está en la lista: falla.
  assert.equal(revisarNombres(['20260101000200_a.sql', '20260101000200_b.sql', '20260101000200_c.sql'], exc).length, 1);
});

test('cambios frente a la base', () => {
  const p = revisarCambios([
    { estado: 'A', ruta: 'supabase/migrations/20280101000300_nueva.sql' },
    { estado: 'M', ruta: 'supabase/migrations/20280101000100_vieja.sql' },
    { estado: 'D', ruta: 'supabase/migrations/20280101000200_borrada.sql' },
    { estado: 'R', anterior: 'supabase/migrations/20280101000150_a.sql', ruta: 'supabase/migrations/20280101000160_a.sql' },
  ]);
  assert.equal(p.length, 3);
  assert.match(p[0], /20280101000100_vieja\.sql» ya existía y fue modificado/);
  assert.match(p[1], /fue borrado/);
  assert.match(p[2], /20280101000150_a\.sql» fue renombrado a/);
});

test('la base: argumento, variable, valor por omisión y SHA de ceros', () => {
  assert.equal(leerBase([], {}), 'origin/main');
  assert.equal(leerBase([], { BASE_REF: 'origin/dev' }), 'origin/dev');
  assert.equal(leerBase(['--base', 'abc'], { BASE_REF: 'x' }), 'abc');
  assert.equal(leerBase(['--base=abc'], {}), 'abc');
  assert.equal(leerBase(['otra'], {}), 'otra');
  assert.equal(leerBase([], { BASE_REF: '0000000000000000000000000000000000000000' }), null);
});

test('de punta a punta en un repositorio git de prueba', (t) => {
  const raiz = mkdtempSync(join(tmpdir(), 'control-migraciones-'));
  t.after(() => rmSync(raiz, { recursive: true, force: true }));
  const git = (...a) => execFileSync('git', ['-C', raiz, '-c', 'user.name=Prueba', '-c', 'user.email=prueba@ejemplo.invalid', ...a], { stdio: 'pipe' });
  const mig = join(raiz, 'supabase/migrations');
  mkdirSync(mig, { recursive: true });
  git('init', '-q', '-b', 'main');
  writeFileSync(join(mig, '20280101000100_uno.sql'), 'create table uno (id int);\n');
  writeFileSync(join(mig, '20280101000200_dos.sql'), 'create table dos (id int);\n');
  writeFileSync(join(mig, '20280101000300_tres.sql'), 'create table tres (id int);\n');
  git('add', '.');
  git('commit', '-q', '-m', 'base');
  git('checkout', '-q', '-b', 'rama');

  // Solo una migración nueva: pasa.
  writeFileSync(join(mig, '20280101000400_cuatro.sql'), 'create table cuatro (id int);\n');
  git('add', '.');
  git('commit', '-q', '-m', 'nueva');
  assert.deepEqual(controlar({ base: 'main', raiz, excepciones: sinExcepciones }).problemas, []);

  // Editar, borrar y renombrar migraciones que ya estaban (con y sin commit): falla por cada una.
  writeFileSync(join(mig, '20280101000100_uno.sql'), 'create table uno (id int, x int);\n');
  git('commit', '-q', '-am', 'editar');
  unlinkSync(join(mig, '20280101000200_dos.sql'));
  renameSync(join(mig, '20280101000300_tres.sql'), join(mig, '20280101000350_tres.sql'));
  git('add', '-A');
  // Un archivo nuevo sin commit con el número de otro: también falla.
  writeFileSync(join(mig, '20280101000400_repetida.sql'), 'select 1;\n');
  const { problemas } = controlar({ base: 'main', raiz, excepciones: sinExcepciones });
  const todo = problemas.join('\n');
  assert.equal(problemas.length, 4, todo);
  assert.match(todo, /20280101000400 está repetido/);
  assert.match(todo, /20280101000100_uno\.sql» ya existía y fue modificado/);
  assert.match(todo, /20280101000200_dos\.sql» fue borrado/);
  assert.match(todo, /20280101000300_tres\.sql» fue renombrado a «supabase\/migrations\/20280101000350_tres\.sql/);

  // Base que no existe: mensaje claro.
  assert.throws(() => controlar({ base: 'origin/no-existe', raiz, excepciones: sinExcepciones }), /fetch-depth: 0/);
  // Sin base (SHA de ceros): solo nombres y números.
  assert.equal(controlar({ base: null, raiz, excepciones: sinExcepciones }).problemas.length, 1);
});
