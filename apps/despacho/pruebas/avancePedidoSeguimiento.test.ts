import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avancePedido, type EnvioAvance } from '../src/lib/pedidos.ts';

// Caso real PED-V9PR3W: 150 t en 2 envíos; 2 camiones del envío 1 y 1 del envío 2 en ruta.
const envios: EnvioAvance[] = [
  { numero: 1, toneladas: 60, camiones_necesarios: 2, camiones: [
    { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 30.02, toneladas_declaradas: null, balanza: true },
    { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 30.03, toneladas_declaradas: null, balanza: true },
  ] },
  { numero: 2, toneladas: 90, camiones_necesarios: 3, camiones: [
    { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 30.01, toneladas_declaradas: null, balanza: true },
  ] },
];

test('suma los camiones en camino de todos los envíos del pedido', () => {
  const a = avancePedido(150, envios);
  assert.equal(a.entregado, 0);
  assert.ok(Math.abs(a.enCamino - 90.06) < 1e-9);
  assert.ok(Math.abs(a.porDespachar - 59.94) < 1e-9);
  assert.ok(Math.abs(a.porEnvio.find((e) => e.numero === 1)!.enCamino - 60.05) < 1e-9);
});

test('con transbordo, lo entregado sale del último tramo y no se cuenta dos veces', () => {
  const a = avancePedido(60, [{ numero: 1, toneladas: 60, camiones_necesarios: 2, camiones: [
    { etapa: 'entregado', tramo: 1, toneladas_cargadas: 30, balanza: true },
    { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 30, balanza: true },
    { etapa: 'entregado', tramo: 2, toneladas_cargadas: null, toneladas_declaradas: 30 },
  ] }]);
  assert.equal(a.entregado, 30);
  assert.equal(a.enCamino, 30);
  assert.equal(a.porDespachar, 0);
});

test('nunca pasa del total del pedido', () => {
  const a = avancePedido(50, envios);
  assert.equal(a.entregado + a.enCamino + a.porDespachar, 50);
});
