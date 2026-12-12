import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cierraA, compararFilas, grupoDeIntencion, horaPeru, minutosLaboralesHoy, relojLaPaz } from '../src/lib/bandejaWhatsapp.ts';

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

test('orden: «Por atender» la que más espera primero; «Todas» lo último arriba; vencidas y urgentes fijas arriba', () => {
  const f = (id: string, p: Partial<{ pendiente_desde: string | null; ultimo_entrante_en: string; minutos: number; urgente: boolean; vencida: boolean }>) => ({
    id, pendiente_desde: null, ultimo_entrante_en: null, ultimo_saliente_en: null, creado_en: '2026-12-01T12:00:00Z', minutos: 0, urgente: false, vencida: false, ...p,
  });
  // Lunes 00:15, cerrado: Santiago esperó 1 h 54 laborales el sábado; los demás escribieron con el local cerrado (0 min).
  const santiago = f('santiago', { pendiente_desde: '2026-12-05T14:05:00Z', ultimo_entrante_en: '2026-12-05T15:49:00Z', minutos: 114 });
  const cecilia = f('cecilia', { pendiente_desde: '2026-12-05T16:29:00Z', ultimo_entrante_en: '2026-12-05T16:29:00Z' });
  const pil = f('pil', { pendiente_desde: '2026-12-06T12:00:00Z', ultimo_entrante_en: '2026-12-06T12:00:00Z' });
  const juan = f('juan', { pendiente_desde: '2026-12-07T01:10:00Z', ultimo_entrante_en: '2026-12-07T01:10:00Z' });
  const filas = [juan, pil, santiago, cecilia];
  assert.deepEqual([...filas].sort(compararFilas('espera')).map((x) => x.id), ['santiago', 'cecilia', 'pil', 'juan']);
  assert.deepEqual([...filas].sort(compararFilas('llegada')).map((x) => x.id), ['juan', 'pil', 'cecilia', 'santiago']);
  // Una vencida (local abierto) y una urgente quedan arriba en los dos modos.
  const vencida = { ...pil, id: 'vencida', vencida: true };
  const urgente = { ...juan, id: 'urgente', urgente: true };
  assert.deepEqual([santiago, vencida, urgente].sort(compararFilas('llegada')).map((x) => x.id), ['urgente', 'vencida', 'santiago']);
  assert.deepEqual([santiago, vencida, urgente].sort(compararFilas('espera')).map((x) => x.id), ['urgente', 'vencida', 'santiago']);
});

test('bandeja v3: una sola escala de espera', async () => {
  const { colorEspera } = await import('../src/lib/bandejaWhatsapp.ts');
  assert.equal(colorEspera(null), 'ninguno');
  assert.equal(colorEspera(0), 'ninguno');
  assert.equal(colorEspera(14), 'ninguno');
  assert.equal(colorEspera(15), 'ambar');
  assert.equal(colorEspera(59), 'ambar');
  assert.equal(colorEspera(60), 'rojo');
  assert.equal(colorEspera(61), 'rojo');
  assert.equal(colorEspera(546), 'rojo');
});

test('bandeja v3: chats de prueba y sin dueño', async () => {
  const { esChatPrueba, esSinDueno, minutosEnteros } = await import('../src/lib/bandejaWhatsapp.ts');
  assert.equal(esChatPrueba('PRUEBA WhatsApp (no usar)'), true);
  assert.equal(esChatPrueba('prueba interna'), true);
  assert.equal(esChatPrueba('Molinos Pruebas SRL'), false);
  assert.equal(esChatPrueba(null), false);
  assert.equal(esSinDueno({ asignado_a: null, minutos: 2, pausada: false }), true);
  assert.equal(esSinDueno({ asignado_a: 'u', minutos: 59, pausada: false }), false);
  assert.equal(esSinDueno({ asignado_a: 'u', minutos: 60, pausada: false }), true);
  assert.equal(esSinDueno({ asignado_a: null, minutos: 0, pausada: true }), false);
  assert.equal(minutosEnteros(480.9), 481);
});
