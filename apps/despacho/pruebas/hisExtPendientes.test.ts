import { test } from 'node:test';
import assert from 'node:assert/strict';
import { pendientesHisExt, silosProvisionales, textoProvisional, type TurnoPorDeclarar } from '../src/lib/hisExtPendientes.ts';

const t = (x: Partial<TurnoPorDeclarar>): TurnoPorDeclarar => ({ turno_id: 'a', fecha: '2026-01-02', linea: 'Harina', turno: 'Mañana', estado: 'cerrado', responsable: 'Jefe', cerrado_en: null, pendiente_kg: 5000, silo_his: 'H-1', silo_soya: 'S-1', ...x });

test('el pendiente dice responsable, fecha y cantidad', () => {
  const [p] = pendientesHisExt([t({})]);
  assert.match(p!.titulo, /02\/01\/2026/);
  assert.match(p!.detalle!, /5\.000 kg/);
  assert.equal(p!.responsable, 'Jefe');
  assert.equal(p!.prioridad, 'alta');
});
test('un turno cerrado sin declarar deja provisionales el silo de HIS-EXT y el de soya', () => {
  assert.deepEqual([...silosProvisionales([t({})])], ['H-1', 'S-1']);
  assert.equal(textoProvisional([t({}), t({ pendiente_kg: 800 })])!.hasta, '5.800 kg');
});
test('un turno abierto se lista, pero todavía no vuelve provisional ningún saldo', () => {
  const a = [t({ estado: 'abierto' })];
  assert.equal(textoProvisional(a), null);
  assert.equal(pendientesHisExt(a)[0]!.prioridad, 'media');
});
