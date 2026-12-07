import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lugarCumple, opcionParaLugar, paisDeLugar, paisDeTexto, paisSugerido } from '../src/lib/lugarPedido.ts';

test('país desde el texto del destino', () => {
  assert.equal(paisDeTexto('lo necesito en Perú'), 'PE');
  assert.equal(paisDeTexto('Puno'), 'PE');
  assert.equal(paisDeTexto('El Alto, La Paz'), 'BO');
  assert.equal(paisDeTexto('Arica'), 'CL');
  assert.equal(paisDeTexto('donde sea'), null);
  assert.equal(paisDeLugar('Desaguadero (Perú) · PE'), 'PE');
});

test('país sugerido: destino primero, si no el número', () => {
  assert.deepEqual(paisSugerido('Perú', 'Bolivia'), { pais: 'Perú', por: 'destino' });
  assert.deepEqual(paisSugerido(null, 'Bolivia'), { pais: 'Bolivia', por: 'telefono' });
  assert.equal(paisSugerido('', null), null);
  // El país que leyó el análisis manda; «Desaguadero» y «Santiago» solos no dicen el país.
  assert.deepEqual(paisSugerido('Desaguadero', 'Perú', 'Bolivia'), { pais: 'Bolivia', por: 'analisis' });
  assert.equal(paisDeTexto('entregar en Desaguadero'), null);
  assert.equal(paisDeTexto('Santiago'), null);
  assert.deepEqual(paisSugerido('Desaguadero', 'Bolivia'), { pais: 'Bolivia', por: 'telefono' });
});

test('lugar pedido frente al cotizado', () => {
  assert.equal(lugarCumple('Perú', 'Planta Yacuiba - Reynales (Yacuiba) · BO'), false);
  assert.equal(lugarCumple('Perú', 'Desaguadero (Perú) · PE'), true);
  assert.equal(lugarCumple('Puno', 'Desaguadero (Perú) · PE'), false);
  assert.equal(lugarCumple('Puno', 'Puno · PE'), true);
  assert.equal(lugarCumple('Desaguadero', 'Paso fronterizo Desaguadero · PE'), true);
  assert.equal(lugarCumple(null, 'Puno · PE'), true);
  assert.equal(lugarCumple('Perú', ''), true);
});

test('opción para «Cambiar a»: prefiere CPT con precio', () => {
  const lugares = [
    { id: 'y', nombre: 'Planta Yacuiba - Reynales (Yacuiba) · BO' },
    { id: 'd', nombre: 'Desaguadero (Perú) · PE' },
    { id: 'f', nombre: 'Paso fronterizo Desaguadero · PE' },
  ];
  const precios = {
    'p1|FCA|y': { precio_lista: 420, incoterm: 'FCA', lugar_id: 'y' },
    'p1|FOB|f': { precio_lista: 480, incoterm: 'FOB', lugar_id: 'f' },
    'p1|CPT|d': { precio_lista: 510, incoterm: 'CPT', lugar_id: 'd' },
  };
  assert.deepEqual(opcionParaLugar('Perú', 'p1', precios, lugares), { incoterm: 'CPT', lugar_id: 'd', nombre: 'Desaguadero (Perú) · PE', precio: 510 });
  assert.equal(opcionParaLugar('Arica', 'p1', precios, lugares), null);
  assert.equal(opcionParaLugar('Perú', 'p2', precios, lugares), null);
});
