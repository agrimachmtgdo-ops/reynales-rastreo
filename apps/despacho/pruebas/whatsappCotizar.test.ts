import { test } from 'node:test';
import assert from 'node:assert/strict';
import { incotermDe, juntarDatos, mismoLugar, presentacionNormal, productoPorNombre, volumenToneladas } from '../src/lib/whatsappCotizar.ts';

test('volumen: camiones × 29 t, toneladas, quintales y kilos', () => {
  assert.deepEqual(volumenToneladas('3 camiones al mes'), { toneladas: 87, camiones: 3 });
  assert.deepEqual(volumenToneladas('60 t'), { toneladas: 60, camiones: null });
  assert.deepEqual(volumenToneladas('2,5 toneladas'), { toneladas: 2.5, camiones: null });
  assert.deepEqual(volumenToneladas('30 qq'), { toneladas: 1.38, camiones: null });
  assert.deepEqual(volumenToneladas('5000 kg'), { toneladas: 5, camiones: null });
  assert.equal(volumenToneladas('bastante'), null);
  assert.equal(volumenToneladas('200 sacos'), null);
});

test('presentación normalizada', () => {
  assert.equal(presentacionNormal('sacos de 50'), 'Sacos de 50 kg');
  assert.equal(presentacionNormal('Bolsas de 50 kg'), 'Sacos de 50 kg');
  assert.equal(presentacionNormal('a granel'), 'Granel');
  assert.equal(presentacionNormal('big bag'), 'big bag');
  assert.equal(presentacionNormal(''), null);
});

test('producto por nombre', () => {
  const productos = [{ id: 'hi', nombre: 'Harina Integral' }, { id: 'sg', nombre: 'Soya en grano' }, { id: 'sgi', nombre: 'Soya en grano industria' }];
  assert.equal(productoPorNombre('harina integral de soya', productos)?.id, 'hi');
  assert.equal(productoPorNombre('Soya en grano industria', productos)?.id, 'sgi');
  assert.equal(productoPorNombre('soya en grano para industria', productos)?.id, 'sg');
  assert.equal(productoPorNombre('harina', productos)?.id, 'hi');
  assert.equal(productoPorNombre('maní', productos), null);
});

test('juntar datos: el más reciente de cada campo', () => {
  assert.deepEqual(juntarDatos([
    { datos: { presentacion: 'granel' } },
    { datos: { producto: 'harina', presentacion: 'sacos' } },
    { datos: { volumen: '3 camiones', destino: '' } },
  ]), { presentacion: 'granel', producto: 'harina', volumen: '3 camiones' });
});

test('Incoterm y lugar', () => {
  assert.equal(incotermDe('cpt Desaguadero'), 'CPT');
  assert.equal(incotermDe('puesto en Puno'), null);
  assert.equal(mismoLugar('Desaguadero, Perú', 'Desaguadero (Perú)'), true);
  assert.equal(mismoLugar('Puno', 'Desaguadero (Perú)'), false);
});
