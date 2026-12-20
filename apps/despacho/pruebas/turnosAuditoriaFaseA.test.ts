import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compararSensor, decisionAprobar, textoFaltantes } from '../src/lib/revisionTurno.ts';
import { notaConteo } from '../src/lib/envasadoSilo.ts';

// Auditoría del módulo de turnos (19-dic-2026) · Fase A, aprobada por Ronald el 20-dic.

test('faltantes: texto para la ficha y la bandeja', () => {
  assert.equal(textoFaltantes(null), null);
  assert.equal(textoFaltantes({ aplica: false, horas: [{ nombre: 'Extrusora - 1' }] }), null, 'con el interruptor apagado no falta nada');
  assert.equal(textoFaltantes({ aplica: true, horas: [], aditivos: [] }), null);
  assert.equal(textoFaltantes({ aplica: true, horas: [{ nombre: 'Extrusora - 1' }, { nombre: 'Extrusora - 2' }], aditivos: [] }),
    'horas de Extrusora - 1, Extrusora - 2');
  assert.equal(textoFaltantes({ aplica: true, horas: [{ nombre: 'Extrusora - 1' }], aditivos: [{ producto: 'Sal', codigo: 'GL-01' }] }),
    'horas de Extrusora - 1 y peso de Sal (GL-01)');
});

test('aprobar: con datos faltantes nadie aprueba, tampoco el administrador', () => {
  const base = { cerrado: true, correccion: false, porDia: false, apruebaTurnos: true, esAdmin: true, propio: false, rojas: [] };
  const d = decisionAprobar({ ...base, faltanDatos: 'horas de Extrusora - 1' });
  assert.equal(d.muestra, true);
  assert.equal(d.puede, false);
  assert.match(d.razon ?? '', /Faltan datos para aprobar: horas de Extrusora - 1/);
  assert.equal(decisionAprobar(base).puede, true, 'sin faltantes se aprueba como antes');
});

// Casos reales de Yacuiba (Extrusora 1 con ESP32): 18-dic mañana 12,00 anotadas y 11,38 del sensor; 18-dic tarde
// 12,00 y 12,00; 17-dic tarde 12,00 anotadas y solo 6,55 h con señal.
test('sensor frente a horas anotadas: margen de 15 min', () => {
  assert.deepEqual(compararSensor(12, { equipo_id: 'a', marcha_h: 12, con_senal_h: 12, turno_h: 12 }), { aviso: false, texto: 'coincide' });
  assert.deepEqual(compararSensor(12, { equipo_id: 'a', marcha_h: 11.38, con_senal_h: 12, turno_h: 12 }), { aviso: true, texto: 'anotó 0,62 h más' });
  assert.deepEqual(compararSensor(12, { equipo_id: 'a', marcha_h: 11.8, con_senal_h: 12, turno_h: 12 }), { aviso: false, texto: 'coincide' });
  const corte = compararSensor(12, { equipo_id: 'a', marcha_h: 6.55, con_senal_h: 6.55, turno_h: 12 });
  assert.equal(corte.aviso, true);
  assert.equal(corte.texto, 'anotó 5,45 h más · sin señal 5,45 h');
  assert.deepEqual(compararSensor(null, { equipo_id: 'a', marcha_h: 10.73, con_senal_h: 11.63, turno_h: 12 }), { aviso: true, texto: 'sin señal 0,37 h' });
  assert.deepEqual(compararSensor(12, null), { aviso: false, texto: null }, 'sin sensor (Extrusora 2) no se compara');
});

test('conteo a ciegas: sin confirmar no se registra; el recuento deja el primer conteo en la nota', () => {
  assert.deepEqual(notaConteo({ confirmado: false, recuentos: '0', primero: '' }, 408), { confirmado: false, nota: null });
  assert.deepEqual(notaConteo({ confirmado: true, recuentos: '0', primero: '402' }, 402), { confirmado: true, nota: null });
  assert.deepEqual(notaConteo({ confirmado: true, recuentos: '1', primero: '402' }, 408),
    { confirmado: true, nota: 'Conteo a ciegas: primer conteo 402, registrado 408 (recontado 1 vez)' });
  assert.equal(notaConteo({ confirmado: true, recuentos: '2', primero: 'x' }, 1250).nota,
    'Conteo a ciegas: primer conteo sin dato, registrado 1.250 (recontado 2 veces)');
});
