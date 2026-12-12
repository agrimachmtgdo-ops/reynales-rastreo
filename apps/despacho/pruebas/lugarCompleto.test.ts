import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lugarCompleto, sinPaisAlFinal } from '../src/lib/incoterms.ts';

test('D2 · no repite el país si el nombre ya lo trae', () => {
  assert.equal(lugarCompleto({ nombre: 'Buenaventura - Colombia', ciudad: 'Buenaventura', pais: 'CO' }), 'Buenaventura, Colombia');
  assert.equal(lugarCompleto({ nombre: 'Arica, Chile', ciudad: 'Arica', pais: 'CL' }), 'Arica, Chile');
  assert.equal(lugarCompleto({ nombre: 'Puno (Perú)', ciudad: 'Puno', pais: 'PE' }), 'Puno, Perú');
  assert.equal(lugarCompleto({ nombre: 'Callao - peru', ciudad: null, pais: 'PE' }), 'Callao, Perú', 'sin tildes ni mayúsculas');
});

test('D2 · sin país en el nombre queda como antes', () => {
  assert.equal(lugarCompleto({ nombre: 'Planta Yacuiba', ciudad: 'Yacuiba', pais: 'BO' }), 'Planta Yacuiba, Bolivia');
  assert.equal(lugarCompleto({ nombre: 'Almacén Warnes', ciudad: 'Santa Cruz', pais: 'BO' }), 'Almacén Warnes, Santa Cruz, Bolivia');
  assert.equal(sinPaisAlFinal('Puerto Chile', 'Chile'), 'Puerto Chile', 'sin separador no se corta');
});

test('D2 · frontera: sigue diciendo el lado', () => {
  assert.equal(lugarCompleto({ nombre: 'Paso fronterizo Desaguadero', ciudad: 'Desaguadero', pais: 'PE', tipo: 'frontera' }), 'Desaguadero, lado peruano (Perú)');
});
