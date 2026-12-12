// Pruebas de scripts/verificar-entorno.mjs (node --test apps/chofer/scripts/verificar-entorno.test.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { verificar } from './verificar-entorno.mjs';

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
  assert.equal(errores.length, 1);
  assert.match(errores[0], /otra base/);
});

test('sin perfil o con uno que no existe, no se publica', () => {
  assert.match(verificar(env('piloto'), eas, undefined)[0], /Indique un perfil/);
  assert.match(verificar(env('piloto'), eas, 'no-existe')[0], /Indique un perfil/);
});
