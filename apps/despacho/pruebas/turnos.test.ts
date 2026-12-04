import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerLecturas, mensajePin } from '../src/lib/turnos.ts';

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
