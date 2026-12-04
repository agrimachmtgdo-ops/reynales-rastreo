import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerLecturas, mensajePin, resumenEventos, turnoOlvidado } from '../src/lib/turnos.ts';

const form = (o: Record<string, string>) => { const f = new FormData(); for (const [k, v] of Object.entries(o)) f.append(k, v); return f; };

test('lecturas con punto de miles y coma decimal', () => {
  const { lecturas, error } = leerLecturas(form({ lectura_a: '48.210', lectura_b: '12904,5', otro: 'x' }));
  assert.equal(error, undefined);
  assert.deepEqual(lecturas, [{ equipo_id: 'a', lectura: 48210 }, { equipo_id: 'b', lectura: 12904.5 }]);
});

test('lectura vacía o inválida marca el campo', () => {
  assert.deepEqual(leerLecturas(form({ lectura_a: '' })).error, { campo: 'lectura_a' });
  assert.deepEqual(leerLecturas(form({ lectura_a: 'abc' })).error, { campo: 'lectura_a' });
});

test('mensajes del PIN', () => {
  assert.equal(mensajePin({ estado: 'ok' }), null);
  assert.match(mensajePin({ estado: 'pin_incorrecto', restantes: 1 })!, /Le queda 1 intento/);
  assert.match(mensajePin({ estado: 'pin_incorrecto', restantes: 3 })!, /Le quedan 3 intentos/);
  assert.match(mensajePin({ estado: 'bloqueado', hasta: '2027-01-05T14:20:00Z' })!, /hasta las 10:20/);
  assert.match(mensajePin({ estado: 'jefe_inactivo' })!, /no está activo/);
});


test('resumen sin anulados, mermas estimadas aparte', () => {
  const r = resumenEventos([
    { tipo: 'consumo', kg: 6000, clase: 'materia_prima', minutos: null, estimada: false, anulado_en: null },
    { tipo: 'consumo', kg: 60000, clase: 'materia_prima', minutos: null, estimada: false, anulado_en: '2027-01-05T10:00:00Z' },
    { tipo: 'consumo', kg: 500, clase: 'aditivo', minutos: null, estimada: false, anulado_en: null },
    { tipo: 'merma', kg: 38, clase: null, minutos: null, estimada: false, anulado_en: null },
    { tipo: 'merma', kg: 12, clase: null, minutos: null, estimada: true, anulado_en: null },
    { tipo: 'parada', kg: null, clase: null, minutos: 25, estimada: false, anulado_en: null },
    { tipo: 'parada', kg: null, clase: null, minutos: 15, estimada: false, anulado_en: null },
  ]);
  assert.deepEqual(r, { soyaKg: 6000, aditivosKg: 500, subproductoKg: 0, mermaKg: 38, mermaEstimadaKg: 12, paradaMin: 40, paradas: 2, eventos: 6, anulados: 1 });
});

test('turno olvidado: 2 horas después de su fin', () => {
  const t = { estado: 'abierto' as const, fecha: '2027-01-05', turno: { nombre: 'Mañana', hora_inicio: '06:00:00', hora_fin: '14:00:00' } };
  // Fin 14:00 La Paz = 18:00 UTC; +2 h = 20:00 UTC.
  assert.equal(turnoOlvidado(t, new Date('2027-01-05T19:59:00Z')), false);
  assert.equal(turnoOlvidado(t, new Date('2027-01-05T20:01:00Z')), true);
  const noche = { ...t, turno: { nombre: 'Noche', hora_inicio: '22:00:00', hora_fin: '06:00:00' } };
  // Fin 06:00 del día siguiente = 10:00 UTC del 6; +2 h = 12:00 UTC.
  assert.equal(turnoOlvidado(noche, new Date('2027-01-06T11:00:00Z')), false);
  assert.equal(turnoOlvidado(noche, new Date('2027-01-06T12:30:00Z')), true);
  assert.equal(turnoOlvidado({ ...t, estado: 'cerrado' }, new Date('2027-01-09T00:00:00Z')), false);
});
