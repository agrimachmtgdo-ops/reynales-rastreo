import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { explicacionRechazo, resultadoRechazo } from '../src/lib/cobroRechazado.ts';

// Decisión 7 · la ficha del cobro, abierta como el servidor y con datos inventados.
const ID = '00000000-0000-4000-8000-000000000001';
const cobro = (o = {}) => ({
  clase: 'cobro', tipo: 'cobro', id: ID, unidad: null, documento: 'C-7', detalle: 'Transferencia', fecha: '2026-11-05', vence: null, moneda: 'BOB', importe: 250, estado: 'confirmado', archivo: null,
  quien: 'Persona de prueba', registrado_en: '2026-11-05T12:00:00Z', tercero_id: ID, tercero: 'Cliente de prueba', saldo: 0, pasos: [], lazos: [], ...o,
});
const rechazo = (o = {}) => ({
  estado: 'confirmado', puede: true, cerrado: true, ingreso: '2026-11-05', hoy: '2026-12-29', desde: '2026-12-01', cuenta: 'Banco de prueba · 0001', conciliado: true, moneda: 'BOB', recibido: 250, importe: 250,
  motivo: null, referencia: null, rechazado_en: null, rechazado_por: null, fecha_efectiva: null, facturas: [{ id: ID, numero: 'F-1', monto: 100 }, { id: ID, numero: 'F-2', monto: 150 }], ...o,
});

function abrir(d: object, r: unknown) {
  const p = spawnSync(process.execPath, ['--conditions=react-server', '--no-warnings', fileURLToPath(new URL('./abrirPagina.mjs', import.meta.url))], {
    encoding: 'utf8', timeout: 60_000, maxBuffer: 20_000_000,
    input: JSON.stringify({ pagina: '(panel)/erp/documento/page.tsx', parametros: { tipo: 'cobro', id: ID }, tablas: [], funciones: { fin_yo: { ve: true, registra: true, restringido: false }, fin_rastro: d, erp_cobro_rechazo_ver: r } }),
  });
  assert.equal(p.status, 0, p.stderr);
  const s = JSON.parse(p.stdout) as { errores: string[]; contenido: string };
  assert.deepEqual(s.errores, []);
  return s.contenido;
}

test('un cobro de un mes cerrado explica que el cierre no cambia y ofrece rechazarlo desde el primer día abierto', () => {
  const t = abrir(cobro(), rechazo());
  assert.match(t, /El mes de 11\/2026 está cerrado y no cambia/);
  assert.match(t, /su conciliación no cambia/);
  assert.match(t, /"nombre":"fecha","etiqueta":"Fecha en que el banco lo rechazó","valor":"2026-12-29","min":"2026-12-01","max":"2026-12-29"/);
  assert.match(t, /F-1/); assert.match(t, /F-2/);
});

test('quien no puede rechazar no ve la acción, y sin la migración la ficha queda como antes', () => {
  assert.doesNotMatch(abrir(cobro(), rechazo({ puede: false })), /Rechazar cobro/);
  const sin = abrir(cobro(), { casos: [{ error: { code: 'PGRST202', message: 'no existe' } }] });
  assert.doesNotMatch(sin, /Rechazar cobro/);
  assert.match(sin, /Documentos relacionados/);
});

test('un cobro rechazado muestra quién, cuándo, la fecha original y la efectiva, y ya no ofrece rechazarlo', () => {
  const t = abrir(cobro({ estado: 'rechazado' }), rechazo({ estado: 'rechazado', puede: false, motivo: 'Lo devolvió el banco', referencia: 'DEV-1', rechazado_por: 'Gerente de prueba', rechazado_en: '2026-12-29T15:00:00Z', fecha_efectiva: '2026-12-28' }));
  assert.match(t, /El ingreso queda en su fecha, 05\/11\/2026 \(mes cerrado, sin cambios\); el dinero salió de la cuenta y la deuda volvió el 28\/12\/2026\./);
  assert.match(t, /Gerente de prueba/); assert.match(t, /DEV-1/);
  assert.doesNotMatch(t, /"nombre":"fecha"/);
});

test('las frases distinguen el mes abierto y el rechazo sin movimiento', () => {
  assert.doesNotMatch(explicacionRechazo({ cerrado: false, ingreso: '2026-12-05' }), /cerrado/);
  assert.match(resultadoRechazo({ fecha_efectiva: null, ingreso: '2026-12-05', cerrado: false }), /no dejó movimiento/);
});
