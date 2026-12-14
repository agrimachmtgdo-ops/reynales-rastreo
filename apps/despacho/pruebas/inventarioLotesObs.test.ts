import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  anidarSacos, diasAtraso, enSilo, estadoMostrado, lineaMovimiento, mapasEnvasado, sinEnvasado, textoGrupo, textoMovimiento, textoOrigenEnvasado,
  ubicacion, venceMostrado, type MovimientoInventario, type ParteEnvasado,
} from '../src/lib/inventarioLotes.ts';

// Caso real: 20 sacos (1.000 kg) de EX-01, lote de silo HIS-261213-01 → lote de sacos HIS-261213-02.
const partes: ParteEnvasado[] = [{ envasado_id: 'e1', silo: 'EX-01', origen_id: 'g1', origen: 'HIS-261213-01', lote_id: 's1', codigo: 'HIS-261213-02', kg: 1000 }];

test('obs. 52 y 53: origen del lote de sacos y destino del granel', () => {
  const { origenDe, destinoDe } = mapasEnvasado(partes);
  assert.equal(textoOrigenEnvasado(origenDe.get('s1')!), 'Envasado de EX-01 ← HIS-261213-01');
  assert.equal(destinoDe.get('e1|g1'), 'HIS-261213-02');
  const m: MovimientoInventario = { lote_id: 'g1', tipo: 'consumo', motivo_tipo: null, unidades: null, kg: -1000, creado_en: '2026-12-13T20:00:00Z', asignacion: null, envasadoA: 'HIS-261213-02' };
  assert.equal(textoMovimiento(m, 'granel'), 'Envasado a sacos → HIS-261213-02 −1.000 kg');
  assert.equal(textoMovimiento({ ...m, envasadoA: null }, 'granel', { consumo: 'Consumo en planta' }), 'Consumo en planta −1.000 kg');
  const dos = mapasEnvasado([...partes, { ...partes[0]!, origen_id: 'g0', origen: 'HIS-261212-01', kg: 200 }]).origenDe.get('s1')!;
  assert.equal(textoOrigenEnvasado(dos), 'Envasado de EX-01 ← HIS-261213-01, HIS-261212-01');
});

test('obs. 54: el envasado no es entrada ni salida en la semana', () => {
  const r = sinEnvasado([
    { kg: -1000, envasado_silo_id: 'e1' }, { kg: 1000, envasado_silo_id: 'e1' }, { kg: 1190, envasado_silo_id: null }, { kg: -500, envasado_silo_id: null },
  ]);
  assert.equal(r.movs.length, 2);
  assert.equal(r.envasadoKg, 1000, 'un solo lado');
  assert.equal(sinEnvasado([{ kg: -1000, envasado_silo_id: 'e1' }]).envasadoKg, 1000, 'grupo que solo tiene el granel');
});

test('obs. 55: granel en silo y su vencimiento', () => {
  const g = { presentacion: 'granel', silo_id: 'ex01', estado: 'en_produccion', fecha_produccion: '2026-12-13', turno: { estado: 'aprobado' }, vence: null };
  assert.equal(enSilo(g), true);
  assert.equal(enSilo({ ...g, turno: { estado: 'abierto' } }), false, 'turno abierto: sigue en producción');
  assert.equal(enSilo({ ...g, estado: 'liberado' }), false);
  assert.equal(enSilo({ ...g, presentacion: 'saco_50' }), false);
  assert.deepEqual(venceMostrado(g, 180), { fecha: '2027-06-11', estimado: true }, 'el de sus sacos: 13/12/2026 + 180 d');
  assert.deepEqual(venceMostrado({ ...g, vence: '2027-06-11' }, 30), { fecha: '2027-06-11', estimado: false });
  assert.deepEqual(venceMostrado(g, 0), { fecha: null, estimado: false });
});

test('obs. 56: atraso del análisis (al día siguiente si el producto no tiene plazo)', () => {
  const l = { estado: 'en_analisis', fecha_produccion: '2026-12-11' };
  assert.equal(diasAtraso(l, '2026-12-14', 0), 2);
  assert.equal(diasAtraso(l, '2026-12-14', 3), 0);
  assert.equal(diasAtraso(l, '2026-12-12', null), 0);
  assert.equal(diasAtraso({ ...l, estado: 'liberado' }, '2026-12-20', 1), 0);
  const nombre = (e: string) => ({ en_analisis: 'En análisis', liberado: 'Liberado' } as Record<string, string>)[e] ?? e;
  assert.deepEqual(estadoMostrado({ ...l, presentacion: 'saco_50' }, '2026-12-14', 1, nombre), { texto: 'Atrasado 2 d', tono: 'rojo', atraso: 2 });
  assert.deepEqual(estadoMostrado({ ...l, presentacion: 'saco_50' }, '2026-12-12', 1, nombre), { texto: 'En análisis', tono: 'ambar', atraso: 0 });
  assert.deepEqual(estadoMostrado({ ...l, presentacion: 'granel', silo_id: 's' }, '2026-12-14', 1, nombre), { texto: 'En silo', tono: 'gris', atraso: 0 });
  assert.equal(estadoMostrado({ ...l, estado: 'liberado', presentacion: 'saco_50' }, '2026-12-14', 1, nombre).tono, 'verde');
});

test('obs. 57: «Por ubicar» gris; rojo solo liberado sin nave', () => {
  assert.equal(ubicacion({ presentacion: 'granel', nave: null, estado: 'liberado' }), null);
  assert.deepEqual(ubicacion({ presentacion: 'saco_50', nave: ' Nave 2 ', estado: 'en_analisis' }), { texto: 'Nave 2', tono: 'normal' });
  assert.deepEqual(ubicacion({ presentacion: 'saco_50', nave: null, estado: 'en_analisis' }), { texto: 'Por ubicar', tono: 'gris' });
  assert.deepEqual(ubicacion({ presentacion: 'saco_50', nave: '', estado: 'liberado' }), { texto: 'Por ubicar', tono: 'rojo' });
});

test('obs. 59 y 60: sacos sangrados bajo su granel, cabecera del grupo y una línea de movimiento', () => {
  const { origenDe } = mapasEnvasado(partes);
  const lotes = [{ id: 's1' }, { id: 'x' }, { id: 'g1' }];
  assert.deepEqual(anidarSacos(lotes, origenDe).map((r) => `${r.lote.id}:${r.nivel}`), ['x:0', 'g1:0', 's1:1']);
  assert.deepEqual(anidarSacos([{ id: 's1' }], origenDe).map((r) => r.nivel), [0], 'sin su granel en la lista queda arriba');
  assert.equal(textoGrupo([
    { presentacion: 'saco_50', saldo_unidades: 20, saldo_kg: 1000 }, { presentacion: 'saco_50', saldo_unidades: 210, saldo_kg: 10500 },
    { presentacion: 'granel', saldo_unidades: null, saldo_kg: 190 },
  ]), '3 lotes · 230 sacos + 190 kg a granel');
  assert.equal(textoGrupo([{ presentacion: 'granel', saldo_unidades: null, saldo_kg: 190 }]), '1 lote · 190 kg a granel');
  const ahora = Date.parse('2026-12-14T12:00:00Z');
  assert.equal(lineaMovimiento('Carga −406 sacos · MSN-1', '2026-12-14T09:00:00Z', ahora), 'Carga −406 sacos · MSN-1 · hace 3 h');
});
