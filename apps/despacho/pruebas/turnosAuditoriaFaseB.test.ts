import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decisionAprobar, textoControles, textoFaltantes, unirFaltantes } from '../src/lib/revisionTurno.ts';

// Auditoría del módulo de turnos (19-dic-2026) · Fase B, aprobada por Ronald el 20-dic.

test('controles pendientes: texto para la ficha y la bandeja', () => {
  assert.equal(textoControles(null), null, 'sin la migración no hay controles');
  assert.equal(textoControles([]), null);
  assert.equal(textoControles(['Falta anotar el equipo y las horas', '2 paradas del sensor sin motivo']),
    'falta anotar el equipo y las horas; 2 paradas del sensor sin motivo');
  assert.equal(textoControles({ no: 'es lista' }), null);
});

test('faltan datos: une horas y aditivos con los controles del cierre', () => {
  const horas = textoFaltantes({ aplica: true, horas: [{ nombre: 'Extrusora - 1' }], aditivos: [] });
  assert.equal(unirFaltantes(horas, textoControles(['Falta el borrador de mermas'])), 'horas de Extrusora - 1; falta el borrador de mermas');
  assert.equal(unirFaltantes(null, null), null);
  const d = decisionAprobar({
    cerrado: true, correccion: false, porDia: false, apruebaTurnos: true, esAdmin: false, propio: false, rojas: [],
    propiaSinRojas: false, faltanDatos: unirFaltantes(null, textoControles(['Falta anotar el equipo y las horas'])),
  });
  assert.equal(d.puede, false, 'sin el equipo anotado no se aprueba');
  assert.match(d.razon ?? '', /falta anotar el equipo/);
});
