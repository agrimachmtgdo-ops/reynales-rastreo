import { test } from 'node:test';
import assert from 'node:assert/strict';
import { archivoLogo, colorSeguro, datosFormularioEmpresa, LOGO_MAX_BYTES, logoSeguro, normalizarEmpresa, normalizarEmpresaPublica,
  respaldoEmpresa, tituloPagina } from '../src/lib/empresaDatos.ts';

test('respaldo: variables del sitio o un nombre neutro', () => {
  assert.deepEqual(respaldoEmpresa(), { nombre_corto: 'Panel', razon_social: 'Panel', logo_url: null });
  assert.deepEqual(respaldoEmpresa({ nombre: ' Planta Norte ', logo: '/logo.png' }),
    { nombre_corto: 'Planta Norte', razon_social: 'Planta Norte', logo_url: '/logo.png' });
});

test('datos públicos: lo de la base manda; lo que falta sale del respaldo', () => {
  const r = respaldoEmpresa({ nombre: 'Respaldo', logo: '/logo.png' });
  assert.deepEqual(normalizarEmpresaPublica({ nombre_corto: 'Acme', razon_social: 'Acme S.R.L.', logo_url: '/logo.png' }, r),
    { nombre_corto: 'Acme', razon_social: 'Acme S.R.L.', logo_url: '/logo.png' });
  // Sin razón social: el nombre corto. Logo quitado en la base: sin logo (no el del respaldo).
  assert.deepEqual(normalizarEmpresaPublica({ nombre_corto: 'Acme', logo_url: null }, r), { nombre_corto: 'Acme', razon_social: 'Acme', logo_url: null });
  // Sin respuesta de la base: todo del respaldo.
  assert.deepEqual(normalizarEmpresaPublica(null, r), r);
});

test('logo: solo https o archivos del sitio', () => {
  assert.equal(logoSeguro('/logo.png'), '/logo.png');
  assert.equal(logoSeguro('https://x.supabase.co/storage/v1/object/public/empresa/logo-a.png'), 'https://x.supabase.co/storage/v1/object/public/empresa/logo-a.png');
  assert.equal(logoSeguro('javascript:alert(1)'), null);
  assert.equal(logoSeguro('data:image/png;base64,AAAA'), null);
  assert.equal(logoSeguro('http://inseguro/logo.png'), null);
  assert.equal(logoSeguro('//otro.sitio/logo.png'), null);
});

test('colores #RRGGBB', () => {
  assert.equal(colorSeguro('#00963F'), '#00963F');
  assert.equal(colorSeguro('red'), null);
  assert.equal(colorSeguro('#123'), null);
});

test('fila completa: tipo planta por defecto y vacíos como null', () => {
  const e = normalizarEmpresa({ nombre_corto: 'Acme', razon_social: 'Acme S.A.', nit: ' ', tipo: 'otro', color_primario: 'azul' }, respaldoEmpresa());
  assert.equal(e.tipo, 'planta');
  assert.equal(e.nit, null);
  assert.equal(e.color_primario, null);
  assert.equal(normalizarEmpresa({ tipo: 'comercial' }, respaldoEmpresa()).tipo, 'comercial');
});

test('título de pestaña', () => {
  assert.equal(tituloPagina({ nombre_corto: 'Acme' }, 'Turnos'), 'Turnos · Acme');
});

test('archivo del logo: PNG o JPG hasta 2 MB, con nombre nuevo', () => {
  assert.deepEqual(archivoLogo('image/png', 1000, 36), { ok: true, nombre: 'logo-10.png' });
  assert.deepEqual(archivoLogo('image/jpeg', 1000, 35), { ok: true, nombre: 'logo-z.jpg' });
  assert.deepEqual(archivoLogo('image/webp', 1000), { ok: false, mensaje: 'El logo debe ser una imagen PNG o JPG.' });
  assert.deepEqual(archivoLogo('image/svg+xml', 1000), { ok: false, mensaje: 'El logo debe ser una imagen PNG o JPG.' });
  assert.equal(archivoLogo('image/png', 0).ok, false);
  assert.equal(archivoLogo('image/png', LOGO_MAX_BYTES).ok, true);
  assert.equal(archivoLogo('image/png', LOGO_MAX_BYTES + 1).ok, false);
});

test('formulario: recorta, y la casilla «sin color» manda el color vacío', () => {
  const f = new Map<string, string>([['razon_social', ' Acme S.A. '], ['nombre_corto', 'Acme'], ['color_primario', '#112233'],
    ['color_primario_quitar', 'on'], ['color_secundario', '#445566'], ['otro', 'x']]);
  assert.deepEqual(datosFormularioEmpresa(f), { razon_social: 'Acme S.A.', nombre_corto: 'Acme', color_primario: '', color_secundario: '#445566' });
});
