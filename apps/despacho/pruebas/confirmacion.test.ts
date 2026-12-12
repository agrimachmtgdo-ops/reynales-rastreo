import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  errorMotivo, esIrreversible, partirPregunta, pasoConfirmar, verboAccion,
  type EstadoConfirmar, type OpcionesConfirmar,
} from '../src/lib/confirmacion.ts';

const cerrado: EstadoConfirmar = { fase: 'cerrado' };
const quitar: OpcionesConfirmar = { titulo: '¿Quitar el lote L-1?', texto: 'Puede volver a agregarlo.', accion: 'Sí, quitar' };
const anular: OpcionesConfirmar = { titulo: '¿Anular la recepción?', accion: 'Sí, anular', peligro: true, motivo: { minimo: 5 } };

test('abre el diálogo con la pregunta y sin motivo escrito', () => {
  const { estado, respuesta } = pasoConfirmar(cerrado, { tipo: 'abrir', opciones: quitar });
  assert.equal(estado.fase, 'abierto');
  assert.equal(respuesta, undefined);
  if (estado.fase === 'abierto') {
    assert.equal(estado.opciones.titulo, '¿Quitar el lote L-1?');
    assert.equal(estado.motivo, '');
    assert.equal(estado.error, null);
  }
});

test('«Volver» (o Esc) cancela: responde no y se cierra', () => {
  const abierto = pasoConfirmar(cerrado, { tipo: 'abrir', opciones: quitar }).estado;
  const { estado, respuesta } = pasoConfirmar(abierto, { tipo: 'cancelar' });
  assert.deepEqual(estado, cerrado);
  assert.deepEqual(respuesta, { ok: false });
});

test('confirmar sin motivo pedido: responde sí y se cierra', () => {
  const abierto = pasoConfirmar(cerrado, { tipo: 'abrir', opciones: quitar }).estado;
  const { estado, respuesta } = pasoConfirmar(abierto, { tipo: 'confirmar' });
  assert.deepEqual(estado, cerrado);
  assert.deepEqual(respuesta, { ok: true, motivo: null });
});

test('con motivo obligatorio: no confirma vacío ni corto, y sí con motivo válido', () => {
  let e = pasoConfirmar(cerrado, { tipo: 'abrir', opciones: anular }).estado;
  let r = pasoConfirmar(e, { tipo: 'confirmar' });
  assert.equal(r.respuesta, undefined, 'vacío no se confirma');
  assert.equal(r.estado.fase === 'abierto' && r.estado.error, 'Escriba el motivo: es obligatorio.');
  e = pasoConfirmar(r.estado, { tipo: 'escribir', motivo: 'mal' }).estado;
  assert.ok(e.fase === 'abierto' && e.error, 'el error se actualiza al escribir');
  r = pasoConfirmar(e, { tipo: 'confirmar' });
  assert.equal(r.respuesta, undefined, 'corto no se confirma');
  e = pasoConfirmar(r.estado, { tipo: 'escribir', motivo: '  Camión equivocado  ' }).estado;
  assert.ok(e.fase === 'abierto' && e.error === null, 'el error se quita al corregir');
  r = pasoConfirmar(e, { tipo: 'confirmar' });
  assert.deepEqual(r.estado, cerrado);
  assert.deepEqual(r.respuesta, { ok: true, motivo: 'Camión equivocado' });
});

test('errorMotivo respeta el máximo y no pide nada si la acción no guarda motivo', () => {
  assert.equal(errorMotivo('', quitar), null);
  assert.equal(errorMotivo('abcdefghijk', { ...anular, motivo: { minimo: 5, maximo: 10 } }), 'El motivo admite hasta 10 letras.');
});

test('acciones sobre un diálogo cerrado no hacen nada', () => {
  assert.deepEqual(pasoConfirmar(cerrado, { tipo: 'confirmar' }), { estado: cerrado });
  assert.deepEqual(pasoConfirmar(cerrado, { tipo: 'cancelar' }), { estado: cerrado });
});

test('partirPregunta: la pregunta va de título y lo demás de consecuencia', () => {
  assert.deepEqual(partirPregunta('Se anulará 140/26. No se puede deshacer. ¿Anular?'),
    { titulo: '¿Anular?', texto: 'Se anulará 140/26. No se puede deshacer.' });
  assert.deepEqual(partirPregunta('¿Quitar esta tarifa del tarifario? Los pedidos ya registrados no cambian.'),
    { titulo: '¿Quitar esta tarifa del tarifario?', texto: 'Los pedidos ya registrados no cambian.' });
  assert.deepEqual(partirPregunta('¿Descartar esta oportunidad?'), { titulo: '¿Descartar esta oportunidad?', texto: null });
  assert.deepEqual(partirPregunta('Sin pregunta'), { titulo: 'Sin pregunta', texto: null });
  // «¿Continuar?» no dice qué se hace: toma el botón.
  assert.deepEqual(partirPregunta('Se cancelará PED-1 y sus envíos pendientes. No se puede deshacer. ¿Continuar?', 'Cancelar pedido'),
    { titulo: '¿Cancelar pedido?', texto: 'Se cancelará PED-1 y sus envíos pendientes. No se puede deshacer.' });
});

test('botón rojo solo si no se puede deshacer; verbo con «Sí, …»', () => {
  assert.equal(esIrreversible('El número anulado no se podrá volver a usar. ¿Anular?'), true);
  assert.equal(esIrreversible('Se anulará X. No se puede deshacer.'), true);
  assert.equal(esIrreversible('¿Quitar esta tarifa?'), false);
  assert.equal(esIrreversible('¿Anular?', 'boton peligro'), true);
  assert.equal(verboAccion('Anular contrato'), 'Sí, anular contrato');
  assert.equal(verboAccion('×'), 'Sí, quitar');
  assert.equal(verboAccion(''), 'Sí, continuar');
  assert.equal(verboAccion('+ Generar pedido'), 'Sí, generar pedido');
  assert.equal(verboAccion('Borrar su PIN (si lo olvidó)'), 'Sí, borrar su PIN');
  assert.equal(verboAccion('(x)'), 'Sí, continuar');
});
