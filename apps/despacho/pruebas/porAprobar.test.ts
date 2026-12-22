import { test } from 'node:test';
import assert from 'node:assert/strict';
import { armarBandeja, diaCorto, haceDias } from '../src/lib/porAprobar.ts';

const HARINA = { id: 'h', nombre: 'Harina integral', registro_consumo: 'turno', cierre_dia_desde: null };
const LECHE = { id: 'l', nombre: 'Soya para leche', registro_consumo: 'dia', cierre_dia_desde: '2026-12-10' };
const lineas = [LECHE, HARINA];
const hoy = '2026-12-19';
const ahora = Date.parse('2026-12-19T16:00:00-04:00');
const sinLotes = { lotes: [], diasLiberacion: () => 0 };

test('fase 3 · bandeja: turnos de harina cerrados sin aprobar, del más antiguo al más nuevo', () => {
  const b = armarBandeja({ lineas, cierres: [], ...sinLotes, turnos: [
    { id: 't2', linea_id: 'h', fecha: '2026-12-16', estado: 'cerrado', nombre: 'HISE-Tarde' },
    { id: 't1', linea_id: 'h', fecha: '2026-12-15', estado: 'cerrado', nombre: 'HISE-Mañana', registro_tardio: true },
    { id: 't3', linea_id: 'h', fecha: '2026-12-16', estado: 'aprobado', nombre: 'HISE-Mañana' },
    { id: 't4', linea_id: 'h', fecha: '2026-12-19', estado: 'abierto', nombre: 'HISE-Mañana' },
  ] }, hoy, ahora);
  assert.deepEqual(b.turnos.map((t) => t.id), ['t1', 't2']);
  assert.equal(b.turnos[0]!.dias, 4);
  assert.equal(b.turnos[0]!.tardio, true);
  assert.equal(b.total, 2);
});

test('fase 3 · bandeja: un turno en corrección no está por aprobar', () => {
  const b = armarBandeja({ lineas, cierres: [], ...sinLotes, turnos: [
    { id: 't1', linea_id: 'h', fecha: '2026-12-18', estado: 'cerrado', correccion_hasta: '2026-12-19T23:00:00-04:00' },
    { id: 't2', linea_id: 'h', fecha: '2026-12-18', estado: 'cerrado', correccion_hasta: '2026-12-19T10:00:00-04:00' },
  ] }, hoy, ahora);
  assert.deepEqual(b.turnos.map((t) => t.id), ['t2']);
});

test('fase 3 · bandeja: la leche se aprueba por día (cierre por aprobar o que falta registrar)', () => {
  const b = armarBandeja({ lineas, ...sinLotes,
    turnos: [
      { id: 'a', linea_id: 'l', fecha: '2026-12-16', estado: 'cerrado' },
      { id: 'b', linea_id: 'l', fecha: '2026-12-16', estado: 'cerrado' },
      { id: 'c', linea_id: 'l', fecha: '2026-12-17', estado: 'cerrado' },
      { id: 'd', linea_id: 'l', fecha: '2026-12-19', estado: 'cerrado' },
      { id: 'e', linea_id: 'l', fecha: '2026-12-09', estado: 'cerrado' },
    ],
    cierres: [
      { id: 'c16', linea_id: 'l', fecha: '2026-12-16', estado: 'registrado' },
      { id: 'c15', linea_id: 'l', fecha: '2026-12-15', estado: 'registrado' },
      { id: 'x17', linea_id: 'l', fecha: '2026-12-17', estado: 'anulado' },
    ],
  }, hoy, ahora);
  // El 9-dic es anterior al cierre por día: se aprueba como turno. Hoy (19) todavía no se espera el cierre.
  assert.deepEqual(b.turnos.map((t) => t.id), ['e']);
  assert.deepEqual(b.cierres.map((c) => [c.fecha, c.falta, c.turnos, c.cierreId]), [
    ['2026-12-15', false, 0, 'c15'],
    ['2026-12-16', false, 2, 'c16'],
    ['2026-12-17', true, 1, null],
  ]);
});

test('fase 3 · bandeja: un cierre aprobado no aparece', () => {
  const b = armarBandeja({ lineas, ...sinLotes,
    turnos: [{ id: 'a', linea_id: 'l', fecha: '2026-12-16', estado: 'cerrado' }],
    cierres: [{ id: 'c', linea_id: 'l', fecha: '2026-12-16', estado: 'aprobado' }],
  }, hoy, ahora);
  assert.equal(b.cierres.length, 0);
});

test('fase 3 · bandeja: lotes en análisis pasados de su plazo, sin los vacíos', () => {
  const b = armarBandeja({ lineas, turnos: [], cierres: [],
    diasLiberacion: (id) => (id === 'p2' ? 3 : 0),
    lotes: [
      { id: '1', codigo: 'SH-261211-01', producto_id: 'p1', producto: 'Soya para leche', estado: 'en_analisis', fecha_produccion: '2026-12-11', saldo_kg: 4100 },
      { id: '2', codigo: 'SH-261218-01', producto_id: 'p1', estado: 'en_analisis', fecha_produccion: '2026-12-18', saldo_kg: 4100 },
      { id: '3', codigo: 'SH-261217-01', producto_id: 'p1', estado: 'en_analisis', fecha_produccion: '2026-12-17', saldo_kg: 4100 },
      { id: '4', codigo: 'X-261215-01', producto_id: 'p2', estado: 'en_analisis', fecha_produccion: '2026-12-15', saldo_kg: 100 },
      { id: '5', codigo: 'SH-261210-01', producto_id: 'p1', estado: 'en_analisis', fecha_produccion: '2026-12-10', saldo_kg: 0 },
      { id: '6', codigo: 'SH-261209-01', producto_id: 'p1', estado: 'liberado', fecha_produccion: '2026-12-09', saldo_kg: 900 },
    ],
  }, hoy, ahora);
  // Plazo 1 día: el del 18 está a tiempo, el del 17 lleva 1 día de atraso. p2 tiene 3 días: el del 15 lleva 1.
  assert.deepEqual(b.lotes.map((l) => [l.codigo, l.atraso]), [['SH-261211-01', 7], ['X-261215-01', 1], ['SH-261217-01', 1]]);
  assert.equal(b.lotes[0]!.producto, 'Soya para leche');
});

test('fase 3 · textos cortos', () => {
  assert.equal(haceDias(0), 'hoy');
  assert.equal(haceDias(1), 'ayer');
  assert.equal(haceDias(5), 'hace 5 días');
  assert.equal(diaCorto('2026-12-09'), '09/12/2026');
});
