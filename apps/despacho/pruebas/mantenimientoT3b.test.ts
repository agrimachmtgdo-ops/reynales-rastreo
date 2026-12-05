import { test } from 'node:test';
import assert from 'node:assert/strict';
import { anchoBarra, avanceTexto, estadoTexto, frecuenciaTexto, leerNumero } from '../src/lib/mantenimiento.ts';

test('T3b: frecuencia y avance como en el diseño', () => {
  assert.equal(frecuenciaTexto({ cada_horas: 300, cada_dias: 30 }), '300 h o 30 días');
  assert.equal(frecuenciaTexto({ cada_horas: null, cada_dias: 7 }), '7 días');
  assert.equal(frecuenciaTexto({ cada_horas: 500, cada_dias: null }), '500 h');
  assert.equal(avanceTexto({ cada_horas: 300, cada_dias: 30, horas: 312, dias: 22 }), '312 h · 22 días');
  assert.equal(avanceTexto({ cada_horas: null, cada_dias: 7, horas: 40, dias: 6 }), '6 de 7 días');
  assert.equal(avanceTexto({ cada_horas: 500, cada_dias: null, horas: 390, dias: 12 }), '390 de 500 h');
});

test('T3b: texto del estado y ancho de la barra', () => {
  assert.equal(estadoTexto({ estado: 'vencida', vence_fecha: null, vence_por: 'horas', dias_restantes: 0 }), 'Vencida');
  assert.equal(estadoTexto({ estado: 'al_dia', vence_fecha: '2026-12-30', vence_por: 'dias', dias_restantes: 25 }), 'Al día');
  assert.equal(estadoTexto({ estado: 'semana', vence_fecha: '2026-12-08', vence_por: 'horas', dias_restantes: 3 }), '~3 días');
  assert.match(estadoTexto({ estado: 'semana', vence_fecha: '2026-12-05', vence_por: 'dias', dias_restantes: 1 }), /^Vence s[aá]b 5\/12$/);
  assert.equal(anchoBarra(150), 100);
  assert.equal(anchoBarra(0), 2);
});

test('T3b: horas con punto de miles o coma decimal', () => {
  assert.equal(leerNumero('1.200'), 1200);
  assert.equal(leerNumero('12,5'), 12.5);
  assert.equal(leerNumero(''), null);
  assert.ok(Number.isNaN(leerNumero('abc')));
});
