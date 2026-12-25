import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { comparar, kilosEn, porTurno, tramoEn, type Simulacion, type SiloSimulado } from '../src/lib/rebalse.ts';

const silo = (codigo: string, final_kg: number): SiloSimulado => ({ id: codigo, codigo, capacidad_kg: 100, inicial_kg: 0, entro_kg: 0, salio_kg: 0, ajuste_kg: 0, final_kg, maximo_kg: final_kg, faltante_kg: 0, origenes: [], confianza: 'alta', motivos: [] });
const sim = (finales: number[], por_ubicar_kg = 0): Simulacion => ({
  desde: '2026-01-05T04:00:00Z', hasta: '2026-01-05T08:00:00Z', silos: finales.map((k, i) => silo(`EX-0${i + 1}`, k)), puntos: [], tramos: [], hechos: [], controles: [], salidas: [],
  ingresos: [{ id: 'a:1', turno: 'a', kg: 60, silos: { 'EX-01': 60 }, por_ubicar_kg: 0 }, { id: 'a:2', turno: 'a', kg: 60, silos: { 'EX-01': 40, 'EX-02': 10 }, por_ubicar_kg: 10 }],
  total: { inicial_kg: 0, producido_kg: 120, envasado_kg: 0, ajuste_kg: 0, final_kg: finales.reduce((a, b) => a + b, 0), por_ubicar_kg, faltante_kg: 0, control_kg: 0 },
});

test('entre dos puntos la línea es recta y en un salto vale lo que quedó después', () => {
  const p = [{ en: '2026-01-05T04:00:00Z', kg: [0, 50], por_ubicar: 0 }, { en: '2026-01-05T06:00:00Z', kg: [100, 50], por_ubicar: 0 }, { en: '2026-01-05T06:00:00Z', kg: [20, 50], por_ubicar: 0 }, { en: '2026-01-05T08:00:00Z', kg: [20, 50], por_ubicar: 8 }];
  assert.deepEqual(kilosEn(p, Date.parse('2026-01-05T05:00:00Z')).kg, [50, 50]);
  assert.deepEqual(kilosEn(p, Date.parse('2026-01-05T06:00:00Z')).kg, [20, 50]);
  assert.equal(kilosEn(p, Date.parse('2026-01-05T07:00:00Z')).por_ubicar, 4);
  assert.deepEqual(kilosEn(p, Date.parse('2026-01-06T00:00:00Z')).kg, [20, 50]);
});

test('el tramo de una hora incluye su comienzo y no su final', () => {
  const t = [{ desde: '2026-01-05T04:00:00Z', hasta: '2026-01-05T06:00:00Z', produccion: 1, por_ubicar: 0, entra: {}, sale: {} }];
  assert.equal(tramoEn(t, Date.parse('2026-01-05T04:00:00Z'))?.produccion, 1);
  assert.equal(tramoEn(t, Date.parse('2026-01-05T06:00:00Z')), null);
});

test('separa los kilos que están en otro silo de los que faltan o sobran en total', () => {
  assert.deepEqual([comparar(sim([80, 20]), { 'EX-01': 20, 'EX-02': 80 }).ubicacion_kg, comparar(sim([80, 20]), { 'EX-01': 20, 'EX-02': 80 }).cantidad_kg], [60, 0]);
  assert.deepEqual([comparar(sim([80, 20]), { 'EX-01': 80, 'EX-02': 50 }).ubicacion_kg, comparar(sim([80, 20]), { 'EX-01': 80, 'EX-02': 50 }).cantidad_kg], [0, -30]);
  assert.deepEqual([comparar(sim([80, 20], 10), { 'EX-01': 80, 'EX-02': 30 }).ubicacion_kg, comparar(sim([80, 20], 10), { 'EX-01': 80, 'EX-02': 30 }).cantidad_kg], [10, 0], 'lo pendiente de ubicación es ubicación, no pérdida');
});

test('un turno suma sus dos extrusoras', () => {
  const [t] = porTurno({ conteo_abierto: null, calculado_en: '', avisos: [], sistema: {}, simulacion: sim([100, 10], 10), turnos: [{ id: 'a', nombre: 'Mañana', desde: '', hasta: '', kg: 120, sistema: null, tarde: false, completo: true }] });
  assert.deepEqual([t!.silos, t!.por_ubicar_kg], [{ 'EX-01': 100, 'EX-02': 10 }, 10]);
});

test('la simulación solo lee: ni la migración escribe ni la pantalla tiene acciones', () => {
  const sql = readFileSync(new URL('../../../supabase/migrations/20280721000100_silos_rebalse_simulacion.sql', import.meta.url), 'utf8').replace(/--.*$/gm, '');
  assert.doesNotMatch(sql, /\b(insert into|update public|delete from|create table|create trigger|alter table)\b/i);
  const pagina = readFileSync(new URL('../src/app/(panel)/produccion/silos/simulacion/page.tsx', import.meta.url), 'utf8');
  assert.doesNotMatch(pagina, /action=|acciones/);
  assert.ok(pagina.indexOf('veSimulacionSilos(permisos)') < pagina.indexOf("rpc('simular_silos_harina'"), 'primero el permiso');
});
