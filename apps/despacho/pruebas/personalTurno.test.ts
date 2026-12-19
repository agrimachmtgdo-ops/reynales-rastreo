import { test } from 'node:test';
import assert from 'node:assert/strict';
import { duracionTurnoH, filasDeEquipo, horasDe, paraEnviar, resumenPersonal, type FilaPersonal } from '../src/lib/personalTurno.ts';

const f = (x: Partial<FilaPersonal>): FilaPersonal => ({ trabajador: 'a', nombre: 'Ana', puesto: null, rol: 'operador', asistencia: 'presente', ...x });

test('Duración del turno, también cruzando la medianoche', () => {
  assert.equal(duracionTurnoH('07:00', '15:00'), 8);
  assert.equal(duracionTurnoH('23:00', '07:00'), 8);
  assert.equal(duracionTurnoH('19:00', '07:00'), 12);
});

test('Horas por asistencia (igual que la base)', () => {
  assert.equal(horasDe(f({}), '19:00', '03:00'), 8);
  assert.equal(horasDe(f({ asistencia: 'falto' }), '19:00', '03:00'), 0);
  assert.equal(horasDe(f({ asistencia: 'tarde', hora: '20:30' }), '19:00', '03:00'), 6.5);
  assert.equal(horasDe(f({ asistencia: 'salio_antes', hora: '01:00' }), '19:00', '03:00'), 6);
  assert.equal(horasDe(f({ asistencia: 'extra', horas: 10 }), '19:00', '03:00'), 10);
  assert.match(String(horasDe(f({ asistencia: 'tarde', hora: '05:00' }), '19:00', '03:00')), /dentro del turno/);
  assert.match(String(horasDe(f({ asistencia: 'tarde' }), '19:00', '03:00')), /llegó/);
  assert.match(String(horasDe(f({ asistencia: 'extra', horas: 7 }), '19:00', '03:00')), /más de 8/);
});

test('Resumen: HH, faltas, reemplazos y errores', () => {
  const filas = [
    f({ trabajador: 'j', nombre: 'Jefe', rol: 'jefe' }),
    f({ trabajador: 'o', nombre: 'Ope', asistencia: 'falto' }),
    f({ trabajador: 'r', nombre: 'Reem', rol: 'reemplazo', reemplaza_a: 'o' }),
  ];
  const r = resumenPersonal(filas, '07:00', '15:00');
  assert.deepEqual([r.hh, r.personas, r.faltas, r.reemplazos, r.errores.length], [16, 2, 1, 1, 0]);
  const mal = resumenPersonal([f({ rol: 'reemplazo', reemplaza_a: null })], '07:00', '15:00');
  assert.match(mal.errores[0]!, /a quién reemplaza/);
  assert.match(resumenPersonal([f({ asistencia: 'falto' })], '07:00', '15:00').errores[0]!, /Nadie trabajó/);
});

test('Equipo precargado y envío sin datos sobrantes', () => {
  const filas = filasDeEquipo({ id: 'e', nombre: 'Grupo 1', jefe: { id: 'j', nombre: 'Jefe', puesto: null }, integrantes: [{ id: 'o', nombre: 'Ope', puesto: 'Ayudante' }] });
  assert.deepEqual(filas.map((x) => x.rol), ['jefe', 'operador']);
  assert.deepEqual(paraEnviar([f({ hora: '08:00', horas: 3 })]), [{ trabajador: 'a', nombre: 'Ana', rol: 'operador', asistencia: 'presente' }]);
  assert.deepEqual(paraEnviar([f({ asistencia: 'tarde', hora: '08:00' })]), [{ trabajador: 'a', nombre: 'Ana', rol: 'operador', asistencia: 'tarde', hora: '08:00' }]);
});
