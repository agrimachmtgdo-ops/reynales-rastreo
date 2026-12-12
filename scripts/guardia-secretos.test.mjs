// Pruebas de la guardia de secretos: node scripts/guardia-secretos.test.mjs
// Los ejemplos se arman al correr (por partes) para que este archivo no parezca tener claves.
import { strict as assert } from 'node:assert';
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

// No se detectan: clave pública, ejemplos, lecturas de variables y la base local de pruebas.
assert.deepEqual(r(`EXPO_PUBLIC_SUPABASE_ANON_KEY=${jwt('anon')}`), []);
assert.deepEqual(r(`NEXT_PUBLIC_SUPABASE_ANON_KEY=sb_publishable_${'x'.repeat(16)}`), []);
assert.deepEqual(r(`D360_API_KEY=xxxxxxxxxxxxxxxxxxxx`), []);
assert.deepEqual(r(`ANTHROPIC_API_KEY=tu-clave-de-anthropic-aqui`), []);
assert.deepEqual(r(`const k = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';`), []);
assert.deepEqual(r(`select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'tareas_clave');`), []);
assert.deepEqual(r(`postgres://postgres:postgres@localhost:5432/postgres`), []);

// La muestra no repite la clave completa.
const [h] = revisarTexto(`k='${'sb_' + 'secret_'}${'a'.repeat(30)}'`);
assert.equal(h.muestra.length <= 13, true);
assert.equal(h.linea, 1);
console.log('ok - guardia de secretos (pruebas)');
