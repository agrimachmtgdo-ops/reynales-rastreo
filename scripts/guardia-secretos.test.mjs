// Pruebas de la guardia de secretos: node scripts/guardia-secretos.test.mjs
// Los ejemplos se arman al correr (por partes) para que este archivo no parezca tener claves.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { revisarTexto } from './guardia-secretos.mjs';

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const jwt = (rol) => ['eyJ' + b64({ alg: 'HS256', typ: 'JWT' }).slice(3), b64({ iss: 'supabase', role: rol, iat: 1, exp: 9 }), 'firmaDePrueba1234567890'].join('.');
const r = (t) => revisarTexto(t).map((h) => h.regla);

// Se detectan.
assert.deepEqual(r(`const k = '${'sb_' + 'secret_'}abcdefghijklmno';`), ['clave secreta de Supabase (sb_secret_)']);
assert.deepEqual(r(`SUPABASE_KEY=${jwt('service_role')}`), ['JWT de Supabase que no es la clave pública']);
assert.equal(r(`x = "${'sk-' + 'ant-'}api03-${'a'.repeat(40)}"`).length >= 1, true);
assert.deepEqual(r(`key: ${'AI' + 'za'}${'B'.repeat(35)}`), ['clave de Google (AIza)']);
assert.deepEqual(r(`-----BEGIN ${'PRIVATE'} KEY-----`), ['clave privada (PEM)']);
assert.deepEqual(r(`token ${'gh' + 'p_'}${'a'.repeat(36)}`), ['token de GitHub']);
assert.deepEqual(r(`DATABASE_URL=postgresql://postgres:${'Sup3r'}Secreta@db.abc.supabase.co:5432/postgres`), ['contraseña en una dirección de base de datos']);
assert.deepEqual(r(`select vault.create_secret('${'f'.repeat(32)}', 'tareas_clave');`), ['secreto escrito en una migración (vault.create_secret con texto fijo)']);
assert.deepEqual(r(`D360_API_KEY=${'Qw7'.repeat(8)}`), ['valor asignado a un secreto del proyecto']);
assert.deepEqual(r(`  "VAPID_PRIVATE_KEY": "${'Zx9_'.repeat(8)}"`), ['valor asignado a un secreto del proyecto']);

// Claves agregadas tras la revisión de especialistas (una prueba por patrón).
const d360 = 'D360' + '-API-KEY';
assert.deepEqual(r(`   ${d360}: ${'Hk3d'.repeat(8)}`), ['clave de 360dialog (cabecera D360-API-KEY)']);
assert.deepEqual(r(`curl -H "${d360}: ${'Hk3d'.repeat(8)}" https://waba-v2.360dialog.io/messages`), ['clave de 360dialog (cabecera D360-API-KEY)']);
assert.deepEqual(r(`headers: { '${d360}': '${'Hk3d'.repeat(8)}' }`), ['clave de 360dialog (cabecera D360-API-KEY)']);
assert.deepEqual(r(`token: '${'EA' + 'AB'}${'w9ZkQ1'.repeat(20)}'`), ['token de Meta (EAA…)']);
assert.deepEqual(r(`Authorization: Bearer ${'EA' + 'AG'}${'w9ZkQ1'.repeat(20)}`), ['token de Meta (EAA…)']);
assert.deepEqual(r(`supabase login --token ${'sb' + 'p_'}${'0a1b2c3d4e'.repeat(4)}`), ['token personal de Supabase (sbp_)']);
assert.deepEqual(r(`SUPABASE_DB_PASSWORD=${'Pq7!'}x#Lm2w`), ['contraseña de la base asignada']);
assert.deepEqual(r(`  "service_role_key": "${'Vb8n'.repeat(6)}",`), ['valor asignado a un secreto del proyecto (JSON o minúscula)']);
assert.deepEqual(r(`{"supabase_access_token":"${'Vb8n'.repeat(6)}"}`), ['valor asignado a un secreto del proyecto (JSON o minúscula)']);
assert.deepEqual(r(`ors: '${'eyJvcm' + 'ciOi'}JhYmNkZWYxMjM0NTY3ODkwIiwiaWQiOiJ4eXoiLCJoIjoibXVybXVyNjQifQ=='`), ['clave de OpenRouteService']);
assert.deepEqual(r(`SUPABASE_ACCESS_TOKEN=${'Tz4k'.repeat(6)}`), ['valor asignado a un secreto del proyecto']);
assert.deepEqual(r(`WHATSAPP_TOKEN=${'Tz4k'.repeat(6)}`), ['valor asignado a un secreto del proyecto']);
assert.deepEqual(r(`SUPABASE_DB_PASSWORD=${'Tz4k'.repeat(6)}`), ['valor asignado a un secreto del proyecto']);

// No se detectan: clave pública, ejemplos, lecturas de variables y la base local de pruebas.
assert.deepEqual(r(`EXPO_PUBLIC_SUPABASE_ANON_KEY=${jwt('anon')}`), []);
assert.deepEqual(r(`NEXT_PUBLIC_SUPABASE_ANON_KEY=sb_publishable_${'x'.repeat(16)}`), []);
assert.deepEqual(r(`D360_API_KEY=xxxxxxxxxxxxxxxxxxxx`), []);
assert.deepEqual(r(`ANTHROPIC_API_KEY=tu-clave-de-anthropic-aqui`), []);
assert.deepEqual(r(`const k = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';`), []);
assert.deepEqual(r(`select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'tareas_clave');`), []);
assert.deepEqual(r(`postgres://postgres:postgres@localhost:5432/postgres`), []);

// Marcadores y usos que ya hay en el repositorio (documentación, funciones, CI): no son claves.
assert.deepEqual(r(`   ${d360}: <clave del paso 5>`), []);
assert.deepEqual(r(`      headers: { '${d360}': apiKey, 'Content-Type': 'application/json' },`), []);
assert.deepEqual(r(`- **Función \`whatsapp-enviar\`** (360dialog, cabecera \`${d360}\`).`), []);
assert.deepEqual(r(`          ${'POSTGRES_'}PASSWORD: postgres`), []); // el nombre va por partes: esta línea no es una asignación
assert.deepEqual(r(`  SUPABASE_DB_PASSWORD: \${{ secrets.SUPABASE_DB_PASSWORD }}`), []);
assert.deepEqual(r(`PGPASSWORD="$SUPABASE_DB_PASSWORD" psql`), []);
assert.deepEqual(r(`SUPABASE_ACCESS_TOKEN=tu-token-personal-aqui`), []);
assert.deepEqual(r(`const t = Deno.env.get('WHATSAPP_TOKEN') ?? '';`), []);
assert.deepEqual(r(`  service_role_key: process.env.SUPABASE_SERVICE_ROLE_KEY,`), []);
assert.deepEqual(r(`export const ENV_BASE = { SUPABASE_URL: 'https://ejemplo.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'clave-servicio' };`), []);
// Un texto base64 largo (imagen incrustada) que contiene «EAA» no es un token de Meta.
assert.deepEqual(r(`'data:image/png;base64,iVBORw0KGgo+EAA${'Qm9vYmFy'.repeat(12)}+/9k='`), []);
// Las imágenes incrustadas que ya hay en el código no dan falso positivo.
const raizRepo = join(dirname(fileURLToPath(import.meta.url)), '..');
assert.deepEqual(revisarTexto(readFileSync(join(raizRepo, 'apps/despacho/src/lib/pdf/logo.ts'), 'utf8')), []);

// La muestra no repite la clave completa.
const [h] = revisarTexto(`k='${'sb_' + 'secret_'}${'a'.repeat(30)}'`);
assert.equal(h.muestra.length <= 13, true);
assert.equal(h.linea, 1);

// Correr la guardia por un enlace simbólico revisa el repositorio de verdad (antes terminaba con 0 sin revisar nada).
const guardia = join(raizRepo, 'scripts', 'guardia-secretos.mjs');
const tmp = mkdtempSync(join(tmpdir(), 'guardia-secretos-'));
try {
  symlinkSync(guardia, join(tmp, 'enlace.mjs'));
  const porEnlace = spawnSync(process.execPath, [join(tmp, 'enlace.mjs')], { encoding: 'utf8' });
  assert.equal(porEnlace.status, 0, porEnlace.stderr);
  const revisados = Number(/ok - guardia de secretos: (\d+) archivo\(s\) revisado\(s\)/.exec(porEnlace.stdout)?.[1] ?? 0);
  assert.equal(revisados > 100, true, `por el enlace solo revisó ${revisados} archivo(s): ${porEnlace.stdout}`);

  // Si no hay archivos que revisar (git ls-files vacío), la guardia falla en vez de decir «ok».
  const vacio = join(tmp, 'repo-vacio');
  mkdirSync(join(vacio, 'scripts'), { recursive: true });
  spawnSync('git', ['init', '-q', vacio]);
  copyFileSync(guardia, join(vacio, 'scripts', 'guardia-secretos.mjs'));
  const sinArchivos = spawnSync(process.execPath, [join(vacio, 'scripts', 'guardia-secretos.mjs')], { encoding: 'utf8' });
  assert.equal(sinArchivos.status, 1, sinArchivos.stdout);
  assert.match(sinArchivos.stderr, /no revisó ningún archivo/);
} finally {
  rmSync(tmp, { recursive: true, force: true });
}
console.log('ok - guardia de secretos (pruebas)');
