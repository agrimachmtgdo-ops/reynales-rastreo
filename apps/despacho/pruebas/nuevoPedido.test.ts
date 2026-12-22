import { test } from 'node:test';
import assert from 'node:assert/strict';
import { nombreCortoLugar, nombreLugar, pedidosParecidos, toneladasSinProgramar } from '../src/lib/nuevoPedido.ts';
import { diaCorto, nivelPlazo, textoDiasRecepcion } from '../src/lib/nuevoPedido.ts';

test('nombreLugar agrega el país sin repetirlo', () => {
  assert.equal(nombreLugar({ nombre: 'Desaguadero (Perú)', ciudad: 'Desaguadero', pais: 'PE' }), 'Desaguadero, Perú');
  assert.equal(nombreLugar({ nombre: 'Paso fronterizo Desaguadero', ciudad: 'Desaguadero', pais: 'PE' }), 'Paso fronterizo Desaguadero, Perú');
  assert.equal(nombreLugar({ nombre: 'El Alto', ciudad: null, pais: 'BO' }), 'El Alto, Bolivia');
  assert.equal(nombreLugar({ nombre: 'Puerto', ciudad: null, pais: 'XX' }), 'Puerto, XX');
});

test('nombreCortoLugar usa la ciudad o el nombre sin país', () => {
  assert.equal(nombreCortoLugar({ nombre: 'Paso fronterizo Desaguadero', ciudad: 'Desaguadero', pais: 'PE' }), 'Desaguadero');
  assert.equal(nombreCortoLugar({ nombre: 'Arica (Chile)', ciudad: null, pais: 'CL' }), 'Arica');
});

test('toneladasSinProgramar descuenta solo envíos vivos', () => {
  const p = { id: '1', codigo: 'PED-A', cliente_id: 'c', producto: 'Harina', toneladas: '290', envios: [
    { toneladas: '145', estado: 'confirmado' }, { toneladas: 29, estado: 'cancelado' }, { toneladas: null, estado: 'planificado' },
  ] };
  assert.equal(toneladasSinProgramar(p), 145);
  assert.equal(toneladasSinProgramar({ ...p, envios: null }), 290);
  assert.equal(toneladasSinProgramar({ ...p, envios: [{ toneladas: 300, estado: 'confirmado' }] }), 0);
});

test('pedidosParecidos: mismo cliente y producto, sin el propio', () => {
  const lista = [
    { id: '1', codigo: 'PED-A', cliente_id: 'c1', producto: 'Harina Integral', toneladas: 290 },
    { id: '2', codigo: 'PED-B', cliente_id: 'c1', producto: 'Soya en grano', toneladas: 100 },
    { id: '3', codigo: 'PED-C', cliente_id: 'c2', producto: 'Harina Integral', toneladas: 50 },
  ];
  assert.deepEqual(pedidosParecidos(lista, 'c1', ' harina integral ').map((p) => p.codigo), ['PED-A']);
  assert.deepEqual(pedidosParecidos(lista, 'c1', 'Harina Integral', '1'), []);
  assert.deepEqual(pedidosParecidos(lista, '', 'Harina Integral'), []);
  assert.deepEqual(pedidosParecidos(lista, 'c1', ''), []);
});

import { cotizacionesLibres, presentacionDeTexto } from '../src/lib/nuevoPedido.ts';

test('presentacionDeTexto igual que la base', () => {
  assert.equal(presentacionDeTexto('Sacos de 50 kg'), 'saco_50');
  assert.equal(presentacionDeTexto('Sacos de 40 kg'), 'saco_40');
  assert.equal(presentacionDeTexto('Granel'), 'granel');
  assert.equal(presentacionDeTexto('Big bag 1.200 kg'), 'big_bag_1200');
  assert.equal(presentacionDeTexto('saco_50'), 'saco_50');
  assert.equal(presentacionDeTexto(''), null);
  assert.equal(presentacionDeTexto('otra cosa'), null);
});

test('cotizacionesLibres: sin pedido vivo', () => {
  const base = { cliente_id: 'c', incoterm: 'CPT', lugar: null, despacho_desde: null, despacho_hasta: null };
  const l = (pedidoEstado: string | null) => ({ producto: 'H', toneladas: 10, presentacion: null, pedidoEstado });
  const lista = [
    { ...base, id: '1', codigo: '138/26', pedidoEstado: null, lineas: [l(null)] },
    { ...base, id: '2', codigo: '139/26', pedidoEstado: 'confirmado', lineas: [l('confirmado')] },
    { ...base, id: '3', codigo: '140/26', pedidoEstado: 'cancelado', lineas: [l('cancelado')] },
    { ...base, id: '4', codigo: '141/26', pedidoEstado: null, lineas: [l(null), l('borrador')] },
  ];
  assert.deepEqual(cotizacionesLibres(lista).map((c) => c.codigo), ['138/26', '140/26']);
});

test('paso 3: semáforo del plazo y textos de días', () => {
  const base = { hoy: '2026-12-07', fecha_limite: '2026-12-13', pais_destino: 'PE', destino: 'X', dias_recepcion: [1, 2, 3, 4, 5, 6],
    llegada: '2026-12-12', limite_no_recibe: 'domingo', ruta: 'R', dias_transito: 4, transito_estimado: false, feriados: [] };
  assert.equal(nivelPlazo({ ...base, ultimo_dia_carga: '2026-12-08', dias_carga: 2 }), 'justo');
  assert.equal(nivelPlazo({ ...base, ultimo_dia_carga: '2026-12-11', dias_carga: 5 }), 'ok');
  assert.equal(nivelPlazo({ ...base, ultimo_dia_carga: '2026-12-05', dias_carga: 0 }), 'no_alcanza');
  assert.equal(nivelPlazo({ ...base, ultimo_dia_carga: null, dias_carga: null }), 'sin_ruta');
  assert.equal(diaCorto('2026-12-12'), 'sáb 12/12/2026');
  assert.equal(textoDiasRecepcion([1, 2, 3, 4, 5, 6]), 'lunes a sábado');
  assert.equal(textoDiasRecepcion([1, 2, 3, 4, 5]), 'lunes a viernes');
  assert.equal(textoDiasRecepcion([1, 3, 5]), 'lun, mié, vie');
});
