import { test } from 'node:test';
import assert from 'node:assert/strict';
import { separarPruebas } from '../src/lib/centroControl.ts';

test('un dispositivo en pruebas se muestra, pero no se compara ni suma a los totales del turno', () => {
  const r = separarPruebas({ filas: [], totales: [] }, [{ id: 'p1', equipo_id: 'e1', inicio: '2026-01-01T10:00:00Z', fin: '2026-01-01T10:30:00Z', con_falla: false }],
    [{ equipo_id: 'e1', linea_id: 'l1' } as Parameters<typeof separarPruebas>[2][number]], Date.parse('2026-01-01T12:00:00Z'));
  assert.equal(r.filas.length, 1);
  assert.equal(r.filas[0].estado.texto, 'Lectura de prueba');
  assert.equal(r.filas[0].variacionS, null);
  assert.equal(r.filas[0].resaltar, false);
  assert.deepEqual(r.totales, []);
});
