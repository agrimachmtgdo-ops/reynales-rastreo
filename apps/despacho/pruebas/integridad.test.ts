import test from 'node:test';
import assert from 'node:assert/strict';
import { agruparIntegridad, type CasoIntegridad } from '../src/lib/integridad.ts';

const caso = (x: Partial<CasoIntegridad>): CasoIntegridad => ({
  regla: 'r', modulo: 'Finanzas', cruce: 'Despacho', gravedad: 'media', titulo: 't', referencia: 'a', detalle: 'd', propuesta: 'p', desde: null, enlace: '/x', ...x,
});

test('agrupa por regla, primero las altas y en el orden del recorrido', () => {
  const g = agruparIntegridad([
    caso({ regla: 'flete' }), caso({ regla: 'flete', referencia: 'b' }),
    caso({ regla: 'cuota', gravedad: 'alta' }), caso({ regla: 'salida', modulo: 'Portería', gravedad: 'alta' }),
  ]);
  assert.deepEqual(g.map((x) => [x.regla, x.casos.length]), [['salida', 1], ['cuota', 1], ['flete', 2]]);
});

test('el filtro por módulo incluye los cruces y conserva cada propuesta distinta una vez', () => {
  const casos = [caso({ regla: 'a', propuesta: 'uno' }), caso({ regla: 'a', propuesta: 'dos' }), caso({ regla: 'a', propuesta: 'uno' }), caso({ regla: 'b', modulo: 'Compras', cruce: 'Producción' })];
  assert.deepEqual(agruparIntegridad(casos, { modulo: 'Despacho' }).map((x) => x.propuestas), [['uno', 'dos']]);
  assert.deepEqual(agruparIntegridad(casos, { regla: 'b' }).map((x) => x.regla), ['b']);
});
