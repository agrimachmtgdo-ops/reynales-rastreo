import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cuadres, filasConciliacion, pideMotivo, type MotivoTurno } from '../src/lib/conciliacionProduccion.ts';
import { leerNumeroMeta, mejorSemana } from '../src/lib/metasProduccion.ts';
import { avanceCapacidad, desvioFactor, leerMetas, METAS, metasDe, tonoDisponibilidad, tonoSilo, valoresDe, type ResumenLinea } from '../src/lib/resumenProduccion.ts';
import { siloSiguiente, silosLlenos, textoCascada, type SiloProducto } from '../src/lib/estimado.ts';
import type { TurnoProduccion } from '../src/lib/reportesProduccion.ts';

const silo = (codigo: string, saldo: number, en_uso = false): SiloProducto =>
  ({ id: codigo, codigo, nombre: null, capacidad_kg: 17000, en_uso, saldo_kg: saldo, lotes: [], envasado_24h_kg: 0 } as unknown as SiloProducto);

test('cascada: siguiente silo = primero vacío en orden, luego el primero con lugar', () => {
  assert.equal(siloSiguiente([silo('EX-01', 17000), silo('EX-02', 7000, true), silo('EX-03', 0), silo('EX-04', 0)])?.codigo, 'EX-03');
  assert.equal(siloSiguiente([silo('EX-01', 0), silo('EX-02', 17000), silo('EX-03', 17000, true), silo('EX-04', 5000)])?.codigo, 'EX-01');
  assert.equal(siloSiguiente([silo('EX-01', 9000), silo('EX-02', 17000), silo('EX-03', 17000, true)])?.codigo, 'EX-01');
  assert.equal(siloSiguiente([silo('EX-01', 17000), silo('EX-02', 17000, true)]), null);
  assert.ok(silosLlenos([silo('EX-01', 17000), silo('EX-02', 18000)]));
  assert.ok(!silosLlenos([silo('EX-01', 17000), silo('EX-02', 100)]));
  assert.ok(!silosLlenos([]));
  assert.equal(textoCascada([{ silo: 'EX-01', kg: 1000 }, { silo: 'EX-02', kg: 23000 }]), 'EX-01 → EX-02');
});

test('metas por línea: lo guardado cambia los semáforos; lo que falta queda con el plan', () => {
  const m = leerMetas({ disponibilidad_bien: 90, disponibilidad_bajo: '75', silo_atencion: 3, velocidad_meta: 1.1 });
  assert.equal(m.disponibilidad.bien, 90);
  assert.equal(m.disponibilidad.bajo, 75);
  assert.equal(m.calidad.bien, METAS.calidad.bien);
  assert.equal(m.velocidad, 1.1);
  assert.equal(tonoDisponibilidad(87.2), 'bien');
  assert.equal(tonoDisponibilidad(87.2, m), 'atencion');
  assert.equal(tonoSilo({ kg: 1000, dias: 4, capacidad_kg: 17000 }, m), 'atencion');
  assert.equal(desvioFactor(0.7, 0.66, leerMetas({ factor_atencion: 2, factor_bajo: 5 })).tono, 'bajo');
  assert.deepEqual(leerMetas(null), METAS);
  assert.deepEqual(leerMetas(valoresDe(m)), m);
  assert.equal(metasDe({ a: m }, 'a'), m);
  assert.equal(metasDe({ a: m }, 'b'), METAS);
  const r = { produccion_kg: 100000, capacidad_kg_h: 2000, horas: { horario_h: 50 } } as unknown as ResumenLinea;
  assert.equal(avanceCapacidad(r).revisar, false);
  assert.equal(avanceCapacidad(r, leerMetas({ capacidad_revisar: 95 })).revisar, true);
});

test('metas: números del formulario', () => {
  assert.equal(leerNumeroMeta('85 %'), 85);
  assert.equal(leerNumeroMeta('1,23'), 1.23);
  assert.equal(leerNumeroMeta('2.000'), 2000);
  assert.equal(leerNumeroMeta('2.465,5'), 2465.5);
  assert.equal(leerNumeroMeta(''), null);
  assert.equal(leerNumeroMeta('—'), null);
  assert.equal(leerNumeroMeta('abc'), undefined);
  assert.deepEqual(mejorSemana([1.23, null, null, null]), { conDatos: 1, mejor: 1.23 });
  assert.deepEqual(mejorSemana([null, null]), { conDatos: 0, mejor: null });
});

const turno = (o: Partial<TurnoProduccion>): TurnoProduccion => ({
  id: 't', fecha: '2026-12-11', estado: 'aprobado', linea_id: 'h', linea: 'Harina integral', codigo: null, estimado: true, turno: 'HISE-Tarde',
  envasado_kg: 0, envasado_unidades: 0, llenado_kg: 0, aditivos_kg: 0, productos: [], horario_h: 12, marcha_h: 12, fuente: 'horario',
  disponibilidad_pct: null, parada_min: 0, ...o,
});

test('conciliación: envasar más de lo estimado pide motivo; lo que queda en el silo no', () => {
  const ts = [
    turno({ id: 'a', fecha: '2026-12-11', llenado_kg: 0, envasado_kg: 10500 }),
    turno({ id: 'b', fecha: '2026-12-12', estado: 'abierto', llenado_kg: 24000, envasado_kg: 1000 }),
    turno({ id: 'c', fecha: '2026-12-10', llenado_kg: 12000, envasado_kg: 3000 }),
    turno({ id: 's', estimado: false, envasado_kg: 30000 }),
  ];
  const filas = filasConciliacion(ts, [], []);
  assert.deepEqual(filas.map((f) => [f.turno.id, f.estado, f.diferenciaKg]), [['b', 'abierto', null], ['a', 'falta_motivo', 10500], ['c', 'sin_diferencia', 0]]);
  const m: MotivoTurno = { turno_id: 'a', motivo: 'envasado_directo', nota: null, por: 'Ronald', en: '2026-12-13' };
  assert.equal(filasConciliacion(ts, [m], [])[1]!.estado, 'con_motivo');
  assert.ok(pideMotivo(51, 0));
  assert.ok(!pideMotivo(100, 24000));
  assert.ok(pideMotivo(300, 24000));
});

test('cuadres: soya Tablero = Reportes, masa y harina con saldo en silos', () => {
  const soya = { linea_id: 's', linea: 'Soya para leche', estimado: false, turnos: 9, envasado_kg: 132650, materia_prima_kg: 179716, his_ext_kg: 43722, descarte_kg: 3343, reproceso_kg: 0, llenado_kg: 0, harina: null } as unknown as ResumenLinea;
  const harina = { linea_id: 'h', linea: 'Harina integral', estimado: true, turnos: 2, envasado_kg: 11500, llenado_kg: 24000, materia_prima_kg: 0,
    harina: { envasado_real_kg: 11500, cortes: [], silos: [] } } as unknown as ResumenLinea;
  const ts = [turno({ id: 'x', linea_id: 's', estimado: false, envasado_kg: 132650 }), turno({ id: 'a', llenado_kg: 0, envasado_kg: 10500 })];
  const filas = filasConciliacion(ts, [], []);
  const c = cuadres([soya, harina], ts, filas, 23000);
  assert.deepEqual(c.map((x) => [x.clave, x.resultado, x.diferenciaKg]), [['envasado', 'cuadra', 0], ['masa', 'cuadra', 1], ['harina', 'falta_motivo', 10500]]);
  assert.equal(c[2]!.cifras, 'Est. 24.000 ≠ envasado 11.500 + saldo est. 23.000 kg');
});
