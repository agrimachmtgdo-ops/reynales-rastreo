import { test } from 'node:test';
import assert from 'node:assert/strict';
import { archivoLogo, colorSeguro, datosFormularioEmpresa, diferenciasConExportador, LOGO_MAX_BYTES, motivoSinCopiaFija, normalizarEmpresa,
  normalizarEmpresaPublica, respaldoEmpresa, tituloPagina, urlLogo } from '../src/lib/empresaDatos.ts';

const SUPA = 'https://abc.supabase.co';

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

test('logo: la base guarda solo el nombre; la dirección se arma con el Supabase de esta base', () => {
  assert.equal(urlLogo('/logo.png', SUPA), '/logo.png');
  assert.equal(urlLogo('logo-a1.png', SUPA), 'https://abc.supabase.co/storage/v1/object/public/empresa/logo-a1.png');
  assert.equal(urlLogo('logo-a1.jpg', `${SUPA}/`), 'https://abc.supabase.co/storage/v1/object/public/empresa/logo-a1.jpg');
  // Nunca apunta a otro sitio ni a otra cosa.
  assert.equal(urlLogo('https://otro.sitio/logo-a1.png', SUPA), null);
  assert.equal(urlLogo('https://abc.supabase.co/storage/v1/object/public/empresa/logo-a1.png', SUPA), null, 'tampoco una dirección completa');
  assert.equal(urlLogo('javascript:alert(1)', SUPA), null);
  assert.equal(urlLogo('data:image/png;base64,AAAA', SUPA), null);
  assert.equal(urlLogo('//otro.sitio/logo.png', SUPA), null);
  assert.equal(urlLogo('../logo-a1.png', SUPA), null);
  assert.equal(urlLogo('/otra/cosa.png', SUPA), null);
  assert.equal(urlLogo('logo-a1.svg', SUPA), null);
  // Sin la dirección de Supabase (o una rara) no se arma nada.
  assert.equal(urlLogo('logo-a1.png', undefined), null);
  assert.equal(urlLogo('logo-a1.png', 'javascript:x'), null);
  assert.equal(urlLogo('logo-a1.png', 'https://abc.supabase.co/otra/ruta'), null);
  assert.equal(urlLogo('logo-a1.png', 'http://localhost:54321'), 'http://localhost:54321/storage/v1/object/public/empresa/logo-a1.png', 'desarrollo local');
  // Los datos públicos y la fila completa resuelven el logo igual.
  const r = respaldoEmpresa();
  assert.equal(normalizarEmpresaPublica({ nombre_corto: 'Acme', logo_url: 'logo-z.png' }, r, SUPA).logo_url, `${SUPA}/storage/v1/object/public/empresa/logo-z.png`);
  assert.equal(normalizarEmpresa({ nombre_corto: 'Acme', logo_url: 'https://malo.com/x.png' }, r, SUPA).logo_url, null);
  assert.equal(respaldoEmpresa({ nombre: 'X', logo: 'logo-q.png', supabaseUrl: SUPA }).logo_url, `${SUPA}/storage/v1/object/public/empresa/logo-q.png`);
});

test('copia fija (proforma, contrato): solo con los datos de la base y el logo incrustado', () => {
  // La base no respondió: el respaldo («Panel», sin logo) no sirve para un documento con huella.
  assert.match(motivoSinCopiaFija({ respaldo: true, logo_url: null }, null)!, /No se pudieron leer los datos de la empresa/);
  assert.match(motivoSinCopiaFija({ respaldo: true, logo_url: '/logo.png' }, 'data:image/png;base64,AA')!, /No se pudieron leer/,
    'aunque el respaldo del sitio traiga nombre y logo');
  // Hay logo pero no se pudo descargar.
  assert.match(motivoSinCopiaFija({ respaldo: false, logo_url: `${SUPA}/storage/v1/object/public/empresa/logo-a.png` }, null)!, /logo/);
  // Bien: datos de la base, con logo incrustado o sin logo a propósito.
  assert.equal(motivoSinCopiaFija({ respaldo: false, logo_url: '/logo.png' }, 'data:image/png;base64,AA'), null);
  assert.equal(motivoSinCopiaFija({ respaldo: false, logo_url: null }, null), null);
});

test('datos compartidos con el exportador: qué es distinto', () => {
  const e = { razon_social: 'Acme S.R.L.', nit: '123456', direccion: null, ciudad: 'Yacuiba', pais: 'Bolivia', telefono: null, correo: 'a@b.bo' };
  assert.deepEqual(diferenciasConExportador(e, { razon_social: 'Acme S.R.L.', nit: '123456', direccion: '', ciudad: 'yacuiba ', pais: 'Bolivia',
    telefono: '', correo: 'A@B.BO', banco: 'Otro dato propio' }), [], 'iguales (sin importar mayúsculas ni espacios; vacío = sin dato)');
  assert.deepEqual(diferenciasConExportador(e, { razon_social: 'Otra S.A.', nit: '999999', ciudad: 'Yacuiba', pais: 'Bolivia', correo: 'a@b.bo' }),
    ['razón social', 'NIT']);
  assert.deepEqual(diferenciasConExportador(e, null), []);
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
