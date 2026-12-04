// Precios → Mercado (M1): estado de la lectura de la SUNAT y su aviso.
import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { leerEstadoMercado, textoAvisoMercado, textoSemana } from '../src/lib/mercado.ts';

test('lee el estado que devuelve estado_mercado()', () => {
  const e = leerEstadoMercado({ ultima_lectura: { leido_en: '2026-12-08T16:00:00Z', ok: true, archivo: 'mb30061226.zip', mensaje: null },
    ultima_lectura_ok: '2026-12-08T16:00:00Z', ultima_semana: '30061226', declaraciones: '42', desde: '2026-10-12', hasta: '2026-12-06', alerta: false });
  assert.equal(e?.declaraciones, 42);
  assert.equal(e?.ultima_lectura?.ok, true);
  assert.equal(leerEstadoMercado(null), null, 'sin permiso la función no devuelve nada');
});

test('semana de la SUNAT en texto', () => {
  assert.equal(textoSemana('23291126'), '23 al 29/11/2026');
  assert.equal(textoSemana(null), '');
  assert.equal(textoSemana('abc'), '');
});

test('aviso solo cuando hay alerta, con el motivo', () => {
  const base = { ultima_lectura_ok: null, ultima_semana: '23291126', declaraciones: 0, desde: null, hasta: null };
  assert.equal(textoAvisoMercado({ ...base, ultima_lectura: null, alerta: false }), null);
  const fallo = textoAvisoMercado({ ...base, alerta: true,
    ultima_lectura: { leido_en: '', ok: false, archivo: null, mensaje: 'Aduanet respondió 503.' } });
  assert.match(fallo!.titulo, /Falló/);
  assert.match(fallo!.detalle, /Aduanet respondió 503/);
  assert.match(fallo!.detalle, /23 al 29\/11\/2026/);
  const atraso = textoAvisoMercado({ ...base, alerta: true,
    ultima_lectura: { leido_en: '', ok: true, archivo: 'mb23291126.zip', mensaje: null } });
  assert.match(atraso!.titulo, /No hay datos nuevos/);
});
