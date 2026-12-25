import test from 'node:test';
import assert from 'node:assert/strict';
import { conflictosHis, detalleTurnoHis, rangoKg, type ConciliacionHisExt } from '../src/lib/conciliacionHis.ts';

// Datos inventados: dos mañanas seguidas con 4.900 kg por asignar cada una y un solo saldo de 4.900 kg.
const turno = (id: string, his_max_kg = 4900) => ({ turno_id: id, fecha: '2027-01-12', turno: 'Mañana', responsable: 'Jefe ficticio', cerrado_en: null, pendiente_kg: 4900, his_max_kg, rechaza: null });
const base = (x: Partial<ConciliacionHisExt> = {}): ConciliacionHisExt => ({ his: { silo: 'H-1', saldo_kg: 4900 }, soya: { silo: 'S-1', saldo_kg: 20000 }, conteo_his: null, turnos: [turno('a'), turno('b')], total_kg: 9800, his_max_kg: 4900,
  proyeccion: { his_min: 0, his_max: 4900, soya_min: 10200, soya_max: 15100, suma: 15100 }, regularizados: [], ...x });

test('dos turnos sobre un saldo: avisa que lo que declare uno falta para el otro', () => {
  const c = conflictosHis(base());
  assert.equal(c.length, 1);
  assert.match(c[0]!, /2 turnos comparten el mismo saldo de H-1: hay 4\.900 kg para los 9\.800 kg/);
});
test('agotado el saldo, lo que falta asignar no pasa solo a soya', () => {
  const c = conflictosHis(base({ his: { silo: 'H-1', saldo_kg: 0 }, his_max_kg: 0, turnos: [turno('b', 0)], total_kg: 4900 }));
  assert.match(c[0]!, /Ya no queda HIS-EXT en H-1 para el turno pendiente\. Lo que falta asignar no pasa solo a soya/);
});
test('un turno con saldo suficiente no tiene conflicto; la soya insuficiente sí', () => {
  assert.deepEqual(conflictosHis(base({ turnos: [turno('a')], total_kg: 4900 })), []);
  assert.match(conflictosHis(base({ turnos: [turno('a')], total_kg: 4900, proyeccion: { his_min: 0, his_max: 4900, soya_min: -900, soya_max: 4000, suma: 4000 } }))[0]!, /Si no se usó HIS-EXT, a S-1 le faltarían 900 kg/);
  assert.match(conflictosHis(base({ turnos: [turno('a')], total_kg: 4900, proyeccion: { his_min: 0, his_max: 4900, soya_min: -5900, soya_max: -1000, suma: -1000 } }))[0]!, /S-1 no alcanza: aun usando todo el HIS-EXT faltarían 1\.000 kg/);
});
test('rango y situación de cada turno', () => {
  assert.equal(rangoKg(0, 4900), 'Entre 0 y 4.900 kg');
  assert.equal(rangoKg(15100, 15100), '15.100 kg');
  assert.equal(detalleTurnoHis({ responsable: 'Jefe ficticio', rechaza: 'Pasaron más de 2 horas' }), 'Jefe ficticio · hay que devolverlo para que declare');
  assert.equal(detalleTurnoHis({ responsable: null, rechaza: null }), 'puede declarar ahora');
});
