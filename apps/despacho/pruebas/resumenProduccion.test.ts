import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  avanceCapacidad, avisosPorAtender, desvioFactor, factorVelocidad, filasPorDia, leerPeriodo, minutosTexto, periodo,
  tonoCalidad, tonoDisponibilidad, tonoSilo, ultimoFactorReal, type ResumenLinea,
} from '../src/lib/resumenProduccion.ts';

const base = (o: Partial<ResumenLinea>): ResumenLinea => ({
  linea_id: 'l', linea: 'Línea', codigo: null, estimado: false, registro_consumo: 'turno', capacidad_kg_h: 2000, desde: '2026-12-07', hasta: '2026-12-13',
  turnos: 1, aprobados: 1, provisionales: 0, envasado_kg: 0, envasado_unidades: 0, envasado_oficial_kg: 0, llenado_kg: 0, llenado_oficial_kg: 0,
  produccion_kg: 0, materia_prima_kg: 0, soya_kg: 0, aditivos_kg: 0, his_ext_kg: 0, descarte_kg: 0, reproceso_kg: 0, merma_kg: 0,
  rendimiento_pct: null, dias_con_rendimiento: 0, dias_sin_cierre: 0,
  horas: { horario_h: 0, marcha_h: 0, planificada_h: 0, parada_min: 0, fuente: 'horario', disponibilidad_pct: null, equipos: [] },
  oee: null, dias: [], productos: [], harina: null, por_atender: [], ...o,
});

test('períodos: 7 días, mes y hoy', () => {
  assert.deepEqual(periodo('7d', '2026-12-13'), { desde: '2026-12-07', hasta: '2026-12-13', titulo: 'Últimos 7 días · 7 de diciembre al 13 de diciembre' });
  assert.equal(periodo('mes', '2026-12-13').desde, '2026-12-01');
  assert.equal(periodo('hoy', '2026-12-13').desde, '2026-12-13');
  assert.equal(leerPeriodo('x'), '7d');
  assert.equal(leerPeriodo('mes'), 'mes');
});

test('semáforos de disponibilidad y calidad con las metas del plan v2', () => {
  assert.equal(tonoDisponibilidad(87.2), 'bien');
  assert.equal(tonoDisponibilidad(80), 'atencion');
  assert.equal(tonoDisponibilidad(69.9), 'bajo');
  assert.equal(tonoDisponibilidad(null), 'neutro');
  assert.equal(tonoCalidad(97.5), 'bien');
  assert.equal(tonoCalidad(96), 'atencion');
  assert.equal(tonoCalidad(94), 'bajo');
});

test('capacidad: pasar la capacidad pide revisar el kg/h (soya real 7–13 dic)', () => {
  const soya = base({ produccion_kg: 132650, horas: { horario_h: 61.7, marcha_h: 53.82, planificada_h: 0, parada_min: 473, fuente: 'horario', disponibilidad_pct: 87.2, equipos: [] } });
  const a = avanceCapacidad(soya);
  assert.equal(a.posibleKg, 123400);
  assert.equal(a.pct, 107.5);
  assert.equal(a.revisar, true);
  assert.equal(a.tono, 'atencion');
  assert.equal(avanceCapacidad(base({ produccion_kg: 100, horas: { ...soya.horas, horario_h: 0 } })).pct, null);
  assert.equal(avanceCapacidad(base({ produccion_kg: 80000, horas: soya.horas })).tono, 'bajo');
});

test('factor de velocidad solo en líneas pesadas', () => {
  assert.equal(factorVelocidad(base({ oee: { disponibilidad_pct: 87, desempeno_pct: 123.2, calidad_pct: 97, oee: 104 } })), 1.23);
  assert.equal(factorVelocidad(base({ estimado: true, oee: { disponibilidad_pct: 100, desempeno_pct: 54.5, calidad_pct: 100, oee: 54 } })), null);
});

test('factor de harina: último real del corte y desvío', () => {
  const cortes = [
    { desde: '2026-12-01', hasta: '2026-12-15', estado: 'por_aprobar', estimado_kg: 134500, real_kg: 79563, diferencia_pct: -40.8, factor_actual: 0.7, factor_propuesto: 0.44, factor_aprobado: null, aprobado_en: null },
  ];
  assert.deepEqual(ultimoFactorReal(cortes), { factor: 0.44, hasta: '2026-12-15', aprobado: false });
  assert.equal(ultimoFactorReal([]), null);
  assert.deepEqual(desvioFactor(0.7, 0.44), { pct: 59.1, tono: 'bajo' });
  assert.equal(desvioFactor(0.47, 0.44).tono, 'atencion');
  assert.equal(desvioFactor(0.45, 0.44).tono, 'bien');
  assert.equal(desvioFactor(0.45, null).tono, 'neutro');
});

test('silos: sobre capacidad y antigüedad', () => {
  assert.equal(tonoSilo({ kg: 23000, dias: 1, capacidad_kg: 17000 }), 'bajo');
  assert.equal(tonoSilo({ kg: 9000, dias: 8, capacidad_kg: 17000 }), 'atencion');
  assert.equal(tonoSilo({ kg: 9000, dias: 15, capacidad_kg: 17000 }), 'bajo');
  assert.equal(tonoSilo({ kg: 9000, dias: 2, capacidad_kg: 17000 }), 'bien');
  assert.equal(tonoSilo({ kg: 0, dias: null, capacidad_kg: 17000 }), 'neutro');
});

test('por atender: de la base y deducidos, lo rojo primero', () => {
  const harina = base({
    linea: 'Harina integral', estimado: true,
    harina: { factor_en_uso: 0.7, envasado_silo_kg: 0, envasado_silo_unidades: 0, envasado_real_kg: 11500,
      cortes: [{ desde: '2026-12-01', hasta: '2026-12-15', estado: 'aprobado', estimado_kg: 1, real_kg: 1, diferencia_pct: 0, factor_actual: 0.7, factor_propuesto: 0.44, factor_aprobado: 0.44, aprobado_en: null }],
      silos: [{ silo_id: 's', codigo: 'EX-01', capacidad_kg: 17000, kg: 23000, lotes: 1, desde: '2026-12-12', dias: 1 }] },
    por_atender: [{ tipo: 'por_aprobar', cantidad: 1 }],
  });
  const soya = base({ linea: 'Soya para leche', produccion_kg: 132650, horas: { horario_h: 61.7, marcha_h: 53.8, planificada_h: 0, parada_min: 0, fuente: 'horario', disponibilidad_pct: 87, equipos: [] },
    por_atender: [{ tipo: 'cierre_dia', cantidad: 2 }] });
  const avisos = avisosPorAtender([harina, soya]);
  assert.equal(avisos.length, 5);
  assert.deepEqual(avisos.map((a) => a.tono), ['bajo', 'bajo', 'atencion', 'atencion', 'atencion']);
  assert.ok(avisos.some((a) => a.texto.includes('Factor de harina integral desactualizado: en uso 0,70 · último real ≈ 0,44')));
  assert.ok(avisos.some((a) => a.texto.startsWith('Harina integral: el silo está lleno (estimado 23.000 kg de 17.000 kg)') && a.href === '/planta/envasar-silo'));
  // P4 · cascada: con un silo lleno y otro con lugar no hay aviso (la harina pasa sola al siguiente).
  const conLugar = { ...harina, harina: { ...harina.harina!, silos: [...harina.harina!.silos, { silo_id: 't', codigo: 'EX-02', capacidad_kg: 17000, kg: 6000, lotes: 1, desde: '2026-12-13', dias: 0 }] } };
  assert.ok(!avisosPorAtender([conLugar]).some((a) => a.texto.includes('lleno')));
  assert.ok(avisos.some((a) => a.texto === 'Soya para leche: 2 días sin cierre del día' && a.href === '/produccion/turnos/cierre'));
  assert.ok(avisos.some((a) => a.texto.includes('revise los kg/h')));
  assert.deepEqual(avisosPorAtender([base({})]), []);
});

test('por día: soya y harina en la misma fila, la más reciente primero', () => {
  const dia = (fecha: string, o: object) => ({ fecha, turnos: 1, aprobados: 1, abiertos: 0, provisional: false, envasado_kg: 0, envasado_unidades: 0, llenado_kg: 0,
    materia_prima_kg: 0, soya_kg: 0, aditivos_kg: 0, his_ext_kg: 0, descarte_kg: 0, reproceso_kg: 0, rendimiento_pct: null, semaforo: null,
    disponibilidad_pct: null, desempeno_pct: null, calidad_pct: null, oee: null, parada_min: 0, ...o });
  const soya = base({ registro_consumo: 'dia', dias: [dia('2026-12-11', { envasado_kg: 28050, soya_kg: 35000, rendimiento_pct: 79.4, disponibilidad_pct: 100, parada_min: 10 }), dia('2026-12-12', { envasado_kg: 27300, disponibilidad_pct: 99 })] });
  const harina = base({ estimado: true, dias: [dia('2026-12-12', { llenado_kg: 12000, envasado_kg: 10500, provisional: true, parada_min: 5 })] });
  const f = filasPorDia([soya, harina]);
  assert.deepEqual(f.map((x) => x.fecha), ['2026-12-12', '2026-12-11']);
  assert.equal(f[0].soyaKg, 27300);
  assert.equal(f[0].sinCierre, true);
  assert.equal(f[0].harinaEstKg, 12000);
  assert.equal(f[0].provisional, true);
  assert.equal(f[0].paradaMin, 5);
  assert.equal(f[1].harinaEstKg, null);
  assert.equal(f[1].rendimiento, 79.4);
});

test('minutos en texto', () => {
  assert.equal(minutosTexto(0), '0 min');
  assert.equal(minutosTexto(25), '25 min');
  assert.equal(minutosTexto(115), '1 h 55 min');
  assert.equal(minutosTexto(120), '2 h');
});
