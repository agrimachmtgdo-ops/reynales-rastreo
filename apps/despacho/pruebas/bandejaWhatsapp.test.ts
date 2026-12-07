import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cierraA, grupoDeIntencion, horaPeru, minutosLaboralesHoy, relojLaPaz } from '../src/lib/bandejaWhatsapp.ts';

const horario = { '1': [['08:00', '12:00'], ['14:00', '18:00']], '6': [['08:00', '12:00']] };
// Lunes 7-dic-2026 08:05 La Paz = 12:05 UTC.
const lunes805 = Date.parse('2026-12-07T12:05:00Z');

test('reloj de La Paz', () => {
  const r = relojLaPaz(lunes805);
  assert.equal(r.dia, 1);
  assert.equal(r.minuto, 8 * 60 + 5);
});

test('cierra a la hora del tramo abierto, o null si está cerrado', () => {
  assert.equal(cierraA(horario, lunes805), '12:00');
  assert.equal(cierraA(horario, Date.parse('2026-12-07T19:00:00Z')), '18:00'); // 15:00
  assert.equal(cierraA(horario, Date.parse('2026-12-07T17:00:00Z')), null); // 13:00 almuerzo
  assert.equal(cierraA(horario, Date.parse('2026-12-06T14:00:00Z')), null); // domingo
});

test('minutos laborales de hoy: el sábado no cuenta, el almuerzo tampoco', () => {
  const sabado1146 = Date.parse('2026-12-05T15:46:00Z');
  assert.equal(minutosLaboralesHoy(horario, sabado1146, lunes805), 5);
  const lunes1150 = Date.parse('2026-12-07T15:50:00Z');
  const lunes1410 = Date.parse('2026-12-07T18:10:00Z');
  assert.equal(minutosLaboralesHoy(horario, lunes1150, lunes1410), 20);
});

test('hora de Perú y grupos del análisis', () => {
  assert.equal(horaPeru('2026-12-07T12:00:00Z'), '7:00');
  assert.equal(grupoDeIntencion('pedido'), 'cotizar');
  assert.equal(grupoDeIntencion('consulta_pago'), 'envio');
  assert.equal(grupoDeIntencion('documentos'), 'producto');
  assert.equal(grupoDeIntencion('cierre'), null);
});
