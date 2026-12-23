import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  errorHoraBoleta, errorPlaca, faltaFotoBoleta, guiaUsada, horaBoleta, numeroBoletaNormal, numerosUsados, placaNormal, taraImposible, ticketUsado,
} from '../src/lib/boletaRecepcion.ts';
import { alertasSalida, gradoDeRecepcion, textoGradoRecepcion } from '../src/lib/recepciones.ts';

test('la misma placa con o sin guion, espacio o minúsculas', () => {
  assert.equal(placaNormal(' 2847-ktr '), '2847KTR');
  assert.equal(placaNormal('2847 KTR'), placaNormal('2847KTR'));
  assert.equal(numeroBoletaNormal('004512'), '4512');
  assert.equal(numeroBoletaNormal('000'), '0');
});

test('placa: ni el número de guía o de ticket, ni solo números o solo letras', () => {
  assert.match(errorPlaca('4512', '', '004512')!, /número de la guía o del ticket/);
  assert.match(errorPlaca('G-590', 'g590', '')!, /número de la guía o del ticket/);
  assert.match(errorPlaca('6090', '1', '2')!, /No parece una placa/);
  assert.match(errorPlaca('CAMION', '1', '2')!, /No parece una placa/);
  for (const buena of ['2847-KTR', '564 GDX', 'AB 123 CD', 'ABC1D23']) assert.equal(errorPlaca(buena, '1', '2'), null, buena);
  assert.equal(errorPlaca('', '1', '2'), null, 'vacía: se avisa como dato faltante');
});

test('ticket repetido por báscula y guía repetida por proveedor', () => {
  const u = numerosUsados([
    { proveedor_id: 'p1', guia: 'G-1', ticket_entrada: '100', ticket_salida: '101', placa: '1111-AAA', lote: { codigo: 'L-2' }, pesaje: 'camion', estado: 'cerrada' },
    { proveedor_id: 'p1', guia: 'G-9', ticket_entrada: '109', ticket_salida: null, placa: '9999-ZZZ', lote: null, pesaje: 'camion', estado: 'rechazada' },
    { proveedor_id: 'p1', guia: 'G-3', ticket_entrada: '7', ticket_salida: null, placa: '3333-CCC', lote: null, pesaje: 'camion', estado: 'en_planta' },
  ]);
  assert.equal(ticketUsado(u, '0100'), 'L-2');
  assert.equal(ticketUsado(u, '101'), 'L-2', 'también el de salida');
  assert.equal(ticketUsado(u, '100', 'plataforma'), null, 'otra báscula, otra numeración');
  assert.equal(ticketUsado(u, '7'), '3333-CCC', 'en planta todavía no tiene lote: dice la placa');
  assert.equal(ticketUsado(u, ''), null);
  assert.equal(guiaUsada(u, 'g1', 'p1'), 'L-2');
  assert.equal(guiaUsada(u, 'g1', 'p2'), null, 'otro proveedor puede tener el mismo número');
  assert.equal(guiaUsada(u, 'G-9', 'p1'), null, 'un rechazado puede volver con su guía');
  assert.equal(ticketUsado(u, '109'), '9999-ZZZ', 'pero no con el mismo ticket');
});

test('hora de la boleta en La Paz: ni futura, ni vieja, ni antes de la entrada', () => {
  const ahora = Date.parse('2026-12-23T18:00:00Z');
  assert.equal(horaBoleta('2026-12-23', '13:30'), '2026-12-23T17:30:00.000Z');
  assert.equal(horaBoleta('2026-12-23', ''), null);
  assert.equal(horaBoleta('2026-12-23', '25:00'), null);
  assert.match(errorHoraBoleta(null, 'entrada', null, ahora)!, /Escriba la hora de entrada/);
  assert.match(errorHoraBoleta('2026-12-23T19:00:00Z', 'entrada', null, ahora)!, /futura/);
  assert.match(errorHoraBoleta('2026-12-01T10:00:00Z', 'salida', null, ahora)!, /15 días/);
  assert.match(errorHoraBoleta('2026-12-23T16:00:00Z', 'salida', '2026-12-23T17:00:00Z', ahora)!, /anterior a la entrada/);
  assert.equal(errorHoraBoleta('2026-12-23T17:30:00Z', 'salida', '2026-12-23T17:00:00Z', ahora), null);
});

test('una tara inventada (saldo cargado como camión) y la foto pendiente', () => {
  assert.equal(taraImposible(48000, 1000), true);
  assert.equal(taraImposible(73000, 18000), false);
  assert.equal(taraImposible(600, 100), false, 'hasta seis veces su peso se acepta');
  assert.equal(faltaFotoBoleta({ pide_boleta: true, foto_boleta: null, estado: 'cerrada', anulada_en: null }), true);
  assert.equal(faltaFotoBoleta({ pide_boleta: false, foto_boleta: null, estado: 'cerrada', anulada_en: null }), false, 'las anteriores no la piden');
  assert.equal(faltaFotoBoleta({ pide_boleta: true, foto_boleta: 'boletas/x.jpg', estado: 'cerrada', anulada_en: null }), false);
});

test('rango normal del neto: el de la base', () => {
  const d = { tipo: 'materia_prima' as const, placa: '2847-KTR', bruto: 68000, tara: 15000, habitual: null, tolerancia: 10, silo: null };
  assert.deepEqual(alertasSalida({ ...d, rangoNeto: { min: 5000, max: 56000 } }), []);
  assert.match(alertasSalida({ ...d, tara: 11000, rangoNeto: { min: 5000, max: 56000 } })[0]!.texto, /5 a 56 t/);
});

test('un aditivo sin análisis dice «Sin análisis», no 100', () => {
  const r = { tipo: 'aditivo' as const, neto_kg: 8000, descuento_kg: 0, grado: null, anulada_en: null, estado: 'cerrada' as const, lote: { codigo: 'A', saldo_kg: 1, estado: 'liberado', analisis: [] } };
  assert.equal(textoGradoRecepcion(gradoDeRecepcion(r)), 'Sin análisis');
  assert.equal(textoGradoRecepcion(gradoDeRecepcion({ ...r, lote: { ...r.lote, analisis: [{ id: '1' }] } })), '—', 'con análisis no lleva grado');
  assert.equal(gradoDeRecepcion({ ...r, estado: 'rechazada' }), null);
  const soya = { ...r, tipo: 'materia_prima' as const, humedad_pct: 13 };
  assert.equal(gradoDeRecepcion({ ...soya, grado: 99.5 }), 99.5);
  assert.equal(gradoDeRecepcion({ ...soya, descuento_kg: 80 }), 99, 'sin tabla de castigos: por su descuento');
  assert.equal(gradoDeRecepcion({ ...soya, humedad_pct: undefined } as never), 'sin_analisis');
});
