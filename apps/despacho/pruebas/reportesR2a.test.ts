// R2a: regla única de salida del camión (la misma que usa la base de datos en salida_camion).
// Las reglas de reportes.ts y costos.ts se prueban en la base (prueba 274), porque esos módulos
// dependen de paquetes que node --test no resuelve sin compilar.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { salidaDeEventos } from '../src/lib/salida.ts';

test('salida = primer evento en camino; si no hay, primer «cargado»', () => {
  assert.equal(salidaDeEventos([]), null);
  assert.equal(
    salidaDeEventos([
      { etapa: 'cargado', ocurrido_en: '2026-12-01T08:00:00-04:00' },
      { etapa: 'cargado', ocurrido_en: '2026-12-01T07:00:00-04:00' },
    ]),
    '2026-12-01T07:00:00-04:00',
  );
  assert.equal(
    salidaDeEventos([
      { etapa: 'cargado', ocurrido_en: '2026-12-01T07:00:00-04:00' },
      { etapa: 'en_frontera', ocurrido_en: '2026-12-02T10:00:00-04:00' },
      { etapa: 'en_ruta', ocurrido_en: '2026-12-01T09:30:00-04:00' },
    ]),
    '2026-12-01T09:30:00-04:00',
  );
  assert.equal(
    salidaDeEventos([{ etapa: 'entregado', ocurrido_en: '2026-12-03T12:00:00-04:00' }]),
    '2026-12-03T12:00:00-04:00',
  );
  assert.equal(salidaDeEventos([{ etapa: 'programado', ocurrido_en: '2026-12-01T06:00:00-04:00' }]), null);
});
