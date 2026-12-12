import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  camionesSinTarifa, divisionEnvio, estadoPorCamion, mensajeEnvioCompleto,
} from '../src/lib/controlDespacho.ts';

const c = (etapa: string, extra: Record<string, unknown> = {}) => ({ etapa, tramo: 1, solicitud_id: 's', ...extra });

test('estado por camión: cuenta cada etapa y omite anulados, ausentes y tramo 2', () => {
  const partes = estadoPorCamion([
    c('entregado'), c('en_ruta'), c('en_ruta'), c('programado'), c('cancelado'),
    c('programado', { ausencia_causa: 'No vino' }), { etapa: 'en_ruta', tramo: 2 },
  ]);
  assert.deepEqual(partes.map((p) => p.texto), ['1 entregado', '2 en ruta', '1 sin cargar']);
});

test('caso Rosa Blanca: 4 camiones, uno sin app no hace ver el envío «pendiente»', () => {
  const partes = estadoPorCamion([c('en_ruta'), c('en_ruta'), c('en_ruta'), c('cargado')]);
  assert.deepEqual(partes.map((p) => p.texto), ['3 en ruta', '1 cargado']);
});

test('dividir: solo con la carga vencida, algo cargado, menos de lo necesario y nada sin cargar', () => {
  const hoy = '2026-12-07';
  assert.equal(divisionEnvio([c('en_ruta'), c('cargado')], 5, '2026-12-04', hoy).sugerir, true);
  assert.deepEqual(divisionEnvio([c('en_ruta'), c('cargado')], 5, '2026-12-04', hoy),
    { cargados: 2, sinCargar: 0, faltan: 3, sugerir: true });
  assert.equal(divisionEnvio([c('en_ruta'), c('programado')], 5, '2026-12-04', hoy).sugerir, false, 'queda uno sin cargar');
  assert.equal(divisionEnvio([c('en_ruta')], 5, '2026-12-07', hoy).sugerir, false, 'la carga es hoy');
  assert.equal(divisionEnvio([], 5, '2026-12-04', hoy).sugerir, false, 'no cargó nada');
  assert.equal(divisionEnvio([c('en_ruta'), c('en_ruta')], 2, '2026-12-04', hoy).sugerir, false, 'ya cargó todo');
  assert.equal(divisionEnvio([c('programado', { fin_carga: '2026-12-04T10:00:00Z' })], 2, '2026-12-04', hoy).cargados, 1,
    'carga cerrada cuenta como cargado');
});

test('sin tarifa: camiones vivos sin pedido', () => {
  const lista = camionesSinTarifa([c('en_ruta'), c('programado', { solicitud_id: null }), c('cancelado', { solicitud_id: null })]);
  assert.equal(lista.length, 1);
});

test('mensaje de envío completo sin el código', () => {
  assert.equal(mensajeEnvioCompleto('ENVIO_COMPLETO: el envío 2 ya tiene sus 4 camiones.'), 'el envío 2 ya tiene sus 4 camiones.');
  assert.equal(mensajeEnvioCompleto('otro error'), null);
});
