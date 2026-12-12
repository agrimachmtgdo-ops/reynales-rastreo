// Pruebas de scripts/verificar-entorno.mjs (node --test apps/chofer/scripts/verificar-entorno.test.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ARCHIVOS_ENV, leerEnv, verificar } from './verificar-entorno.mjs';

const require = createRequire(import.meta.url);
const { problemasVariables } = require('./variables-base.cjs');

const eas = JSON.parse(readFileSync(new URL('../eas.json', import.meta.url), 'utf8'));
const env = (perfil) => eas.build[perfil].env;

test('cada perfil de eas.json trae su dirección y su clave pública', () => {
  for (const [nombre, perfil] of Object.entries(eas.build)) {
    assert.match(perfil.env?.EXPO_PUBLIC_SUPABASE_URL ?? '', /^https:\/\/[a-z0-9.-]+\.supabase\.co$/, nombre);
    assert.ok(perfil.env?.EXPO_PUBLIC_SUPABASE_ANON_KEY, nombre);
    assert.ok(perfil.channel, nombre);
  }
});

test('los perfiles de hoy (piloto y producción) apuntan a la misma base; los nuevos, a otras', () => {
  assert.equal(env('piloto').EXPO_PUBLIC_SUPABASE_URL, env('produccion').EXPO_PUBLIC_SUPABASE_URL);
  assert.equal(env('piloto').EXPO_PUBLIC_SUPABASE_ANON_KEY, env('produccion').EXPO_PUBLIC_SUPABASE_ANON_KEY);
  for (const nuevo of ['monteagudo', 'agrimach']) {
    assert.notEqual(env(nuevo).EXPO_PUBLIC_SUPABASE_URL, env('piloto').EXPO_PUBLIC_SUPABASE_URL, nuevo);
  }
});

test('con las variables del perfil, se puede publicar', () => {
  assert.deepEqual(verificar(env('piloto'), eas, 'piloto'), []);
  assert.deepEqual(verificar(env('monteagudo'), eas, 'monteagudo'), []);
});

test('sin variables, no se publica', () => {
  const errores = verificar({}, eas, 'piloto');
  assert.equal(errores.length, 2);
  assert.match(errores[0], /EXPO_PUBLIC_SUPABASE_URL/);
});

test('con la base de otro perfil, no se publica', () => {
  const errores = verificar(env('monteagudo'), eas, 'piloto');
  assert.equal(errores.length, 2);
  assert.match(errores[0], /otra base/);
  assert.match(errores[1], /clave pública no es la del perfil/);
});

test('sin perfil o con uno que no existe, no se publica', () => {
  assert.match(verificar(env('piloto'), eas, undefined)[0], /Indique un perfil/);
  assert.match(verificar(env('piloto'), eas, 'no-existe')[0], /Indique un perfil/);
});

test('con la clave de otra base, no se publica (se revisa la clave, no solo la dirección)', () => {
  const errores = verificar({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_ANON_KEY: 'sb_publishable_de_otra_base' }, eas, 'piloto');
  assert.equal(errores.length, 1);
  assert.match(errores[0], /clave pública no es la del perfil/);
});

test('una clave secreta o que no es la pública, nunca', () => {
  const jwt = (rol) => ['eyJhbGciOiJIUzI1NiJ9', Buffer.from(JSON.stringify({ role: rol })).toString('base64url'), 'firma'].join('.');
  assert.match(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_ANON_KEY: 'sb_secret_abc' })[0], /SECRETA/);
  assert.match(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_ANON_KEY: jwt('service_role') })[0], /service_role/);
  assert.match(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_ANON_KEY: 'cualquier-cosa' })[0], /no parece una clave pública/);
  assert.deepEqual(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_ANON_KEY: jwt('anon') }), []);
  assert.match(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_URL: 'http://localhost' })[0], /no es una dirección válida/);
  assert.match(problemasVariables({ ...env('piloto'), EXPO_PUBLIC_SUPABASE_URL: env('piloto').EXPO_PUBLIC_SUPABASE_URL + '/rest/v1' })[0],
    /no es una dirección válida/);
});

test('lee también .env.production y .env.production.local, en el orden de Expo; el entorno manda', () => {
  const dir = mkdtempSync(join(tmpdir(), 'chofer-env-'));
  try {
    writeFileSync(join(dir, '.env'), 'EXPO_PUBLIC_SUPABASE_URL=https://desde-env.supabase.co\nEXPO_PUBLIC_SUPABASE_ANON_KEY=sb_publishable_env\n');
    writeFileSync(join(dir, '.env.production'), 'EXPO_PUBLIC_SUPABASE_URL="https://desde-production.supabase.co"\n');
    assert.equal(leerEnv(dir, {}).EXPO_PUBLIC_SUPABASE_URL, 'https://desde-production.supabase.co');
    assert.equal(leerEnv(dir, {}).EXPO_PUBLIC_SUPABASE_ANON_KEY, 'sb_publishable_env');
    writeFileSync(join(dir, '.env.production.local'), "EXPO_PUBLIC_SUPABASE_ANON_KEY='sb_publishable_local'\n");
    assert.equal(leerEnv(dir, {}).EXPO_PUBLIC_SUPABASE_ANON_KEY, 'sb_publishable_local');
    assert.equal(leerEnv(dir, { EXPO_PUBLIC_SUPABASE_ANON_KEY: 'sb_publishable_entorno' }).EXPO_PUBLIC_SUPABASE_ANON_KEY,
      'sb_publishable_entorno');
    assert.deepEqual(ARCHIVOS_ENV, ['.env.production.local', '.env.local', '.env.production', '.env']);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('app.config.js: en modo producción (eas update, expo export, eas build) sin la base correcta, se detiene', () => {
  const crearConfig = require('../app.config.js');
  const config = { name: 'Reynales Chofer' };
  const antes = { ...process.env };
  try {
    for (const k of ['EXPO_PUBLIC_SUPABASE_URL', 'EXPO_PUBLIC_SUPABASE_ANON_KEY']) delete process.env[k];
    process.env.NODE_ENV = 'production';
    assert.throws(() => crearConfig({ config }), /no se publica ni se compila sin la base correcta[\s\S]*EXPO_PUBLIC_SUPABASE_URL[\s\S]*EXPO_PUBLIC_SUPABASE_ANON_KEY/);
    process.env.EXPO_PUBLIC_SUPABASE_URL = env('produccion').EXPO_PUBLIC_SUPABASE_URL;
    assert.throws(() => crearConfig({ config }), /EXPO_PUBLIC_SUPABASE_ANON_KEY/);
    process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY = env('produccion').EXPO_PUBLIC_SUPABASE_ANON_KEY;
    assert.equal(crearConfig({ config }), config);
    // En desarrollo (expo start) no se detiene: solo avisa la app.
    for (const k of ['EXPO_PUBLIC_SUPABASE_URL', 'EXPO_PUBLIC_SUPABASE_ANON_KEY']) delete process.env[k];
    process.env.NODE_ENV = 'development';
    assert.equal(crearConfig({ config }), config);
  } finally {
    for (const k of Object.keys(process.env)) if (!(k in antes)) delete process.env[k];
    Object.assign(process.env, antes);
  }
});

test('las publicaciones a mano revisan la base antes de «eas update»', () => {
  const paquete = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  for (const canal of ['piloto', 'produccion']) {
    assert.match(paquete.scripts[`actualizar:${canal}`],
      new RegExp(`^node scripts/verificar-entorno\\.mjs ${canal} && eas update --channel ${canal} `));
  }
});
