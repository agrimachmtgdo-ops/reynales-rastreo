import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  balanceMasa, confiabilidad, envasadoPorDia, equipoObligatorio, leerPestana, minutosPorTipo, paretoParadas, porEquipo, porProducto,
  rendimientoPorDia, totalesTurnos, type ParadaProduccion, type TurnoProduccion,
} from '../src/lib/reportesProduccion.ts';
import type { ResumenLinea } from '../src/lib/resumenProduccion.ts';

const turno = (o: Partial<TurnoProduccion>): TurnoProduccion => ({
  id: 't', fecha: '2026-12-10', estado: 'aprobado', linea_id: 'L1', linea: 'Soya para leche', codigo: 'SL', estimado: false, turno: 'Mañana',
  envasado_kg: 0, envasado_unidades: 0, llenado_kg: 0, aditivos_kg: 0, productos: [], horario_h: 8, marcha_h: 8, fuente: 'horario',
  disponibilidad_pct: 100, parada_min: 0, ...o,
});
const parada = (o: Partial<ParadaProduccion>): ParadaProduccion => ({
  id: 'p', turno_id: 't', fecha: '2026-12-10', turno: 'Mañana', estado_turno: 'aprobado', linea_id: 'L1', linea: 'Soya para leche',
  motivo_id: null, motivo: 'Otro', categoria: 'operacion', tipo: 'no_planificada', equipo_id: null, equipo: null, inicio: null, fin: null,
  abierta: false, minutos: 0, nota: null, ...o,
});

test('pestaña por defecto: producción', () => {
  assert.equal(leerPestana(undefined), 'produccion');
  assert.equal(leerPestana('paradas'), 'paradas');
  assert.equal(leerPestana('x'), 'produccion');
});

test('totales de turnos: kg/h sobre marcha y disponibilidad = marcha ÷ horario', () => {
  const t = totalesTurnos([
    turno({ envasado_kg: 16_000, envasado_unidades: 320, marcha_h: 7, parada_min: 60 }),
    turno({ id: 't2', estado: 'cerrado', envasado_kg: 14_000, envasado_unidades: 280, marcha_h: 6 }),
  ]);
  assert.equal(t.turnos, 2);
  assert.equal(t.aprobados, 1);
  assert.equal(t.envasadoKg, 30_000);
  assert.equal(t.kgPorHora, Math.round(30_000 / 13));
  assert.equal(t.disponibilidadPct, 81.3);
  assert.equal(t.paradaMin, 60);
});

test('por producto suma presentaciones y el % cierra en 100', () => {
  const f = porProducto([
    turno({ productos: [{ producto: 'C-1', presentacion: '50 kg', kg: 6000, unidades: 120 }, { producto: 'C-2', presentacion: '50 kg', kg: 2000, unidades: 40 }] }),
    turno({ productos: [{ producto: 'C-1', presentacion: '50 kg', kg: 2000, unidades: 40 }] }),
  ]);
  assert.equal(f[0]!.producto, 'C-1');
  assert.equal(f[0]!.kg, 8000);
  assert.equal(f[0]!.pct + f[1]!.pct, 100);
});

test('envasado por día: provisional si algún turno no está aprobado; orden ascendente', () => {
  const d = envasadoPorDia([turno({ fecha: '2026-12-11', envasado_kg: 5, estado: 'cerrado' }), turno({ fecha: '2026-12-10', envasado_kg: 7 })]);
  assert.deepEqual(d.map((x) => [x.fecha, x.kg, x.provisional]), [['2026-12-10', 7, false], ['2026-12-11', 5, true]]);
});

test('Pareto de paradas: de más a menos con acumulado al 100 %', () => {
  const p = paretoParadas([
    parada({ motivo: 'Corte de energía', categoria: 'externa', tipo: 'externa', minutos: 170 }),
    parada({ motivo: 'Cambio de clase o mallas', minutos: 190 }),
    parada({ motivo: 'Falla mecánica', categoria: 'mecanica', minutos: 113 }),
  ]);
  assert.deepEqual(p.map((x) => x.motivo), ['Cambio de clase o mallas', 'Corte de energía', 'Falla mecánica']);
  assert.equal(p[2]!.acumuladoPct, 100);
  assert.equal(p[1]!.tipo, 'externa');
  const tipos = minutosPorTipo([parada({ minutos: 10 }), parada({ tipo: 'planificada', minutos: 30 })]);
  assert.equal(tipos.no_planificada.minutos, 10);
  assert.equal(tipos.planificada.veces, 1);
});

test('MTBF y MTTR solo con fallas mecánicas o eléctricas no planificadas', () => {
  const ps = [
    parada({ categoria: 'mecanica', minutos: 60, equipo_id: 'E1', equipo: 'Extrusora 1' }),
    parada({ categoria: 'electrica', minutos: 30, equipo_id: 'E1', equipo: 'Extrusora 1' }),
    parada({ categoria: 'mecanica', tipo: 'planificada', minutos: 240 }),
    parada({ categoria: 'operacion', minutos: 100 }),
    parada({ categoria: 'mecanica', minutos: 113, linea_id: 'L1' }),
  ];
  const c = confiabilidad(ps, 90);
  assert.equal(c.fallas, 3);
  assert.equal(c.mtbfH, 30);
  assert.equal(c.mttrMin, Math.round(203 / 3));
  const e = porEquipo(ps, [turno({ marcha_h: 45 }), turno({ marcha_h: 45 })]);
  assert.deepEqual(e.map((x) => [x.equipo, x.fallas, x.sinEquipo]), [['Extrusora 1', 2, false], ['Sin equipo', 1, true]]);
  assert.equal(e[0]!.mtbfH, 45);
  assert.equal(confiabilidad([], 10).mtbfH, null);
});

test('equipo obligatorio: falla mecánica o eléctrica, no planificada y línea con equipos', () => {
  assert.equal(equipoObligatorio('mecanica', 'no_planificada', true), true);
  assert.equal(equipoObligatorio('electrica', 'externa', true), true);
  assert.equal(equipoObligatorio('mecanica', 'planificada', true), false);
  assert.equal(equipoObligatorio('operacion', 'no_planificada', true), false);
  assert.equal(equipoObligatorio('mecanica', 'no_planificada', false), false);
});

const linea = (o: Partial<ResumenLinea>): ResumenLinea => ({
  linea_id: 'L1', linea: 'Soya para leche', codigo: 'SL', estimado: false, registro_consumo: 'dia', capacidad_kg_h: 2000, desde: '', hasta: '',
  turnos: 1, aprobados: 1, provisionales: 0, envasado_kg: 0, envasado_unidades: 0, envasado_oficial_kg: 0, llenado_kg: 0, llenado_oficial_kg: 0,
  produccion_kg: 0, materia_prima_kg: 0, soya_kg: 0, aditivos_kg: 0, his_ext_kg: 0, descarte_kg: 0, reproceso_kg: 0, merma_kg: 0,
  rendimiento_pct: null, dias_con_rendimiento: 0, dias_sin_cierre: 0,
  horas: { horario_h: 0, marcha_h: 0, planificada_h: 0, parada_min: 0, fuente: 'horario', disponibilidad_pct: null, equipos: [] },
  oee: null, dias: [], productos: [], harina: null, por_atender: [], ...o,
});

test('balance de masa: productos + HIS-EXT + descarte + resto = materia prima', () => {
  const b = balanceMasa(linea({
    materia_prima_kg: 10_000, his_ext_kg: 1500, descarte_kg: 300,
    productos: [{ producto_id: 'a', producto: 'C-1', presentacion: '50 kg', kg: 6000, unidades: 120, origen: 'turno' },
      { producto_id: 'b', producto: 'C-2', presentacion: '50 kg', kg: 1500, unidades: 30, origen: 'turno' }],
  }));
  assert.equal(b.tramos.reduce((s, t) => s + t.kg, 0), 10_000);
  assert.equal(b.tramos.at(-1)!.kg, 700);
  assert.equal(b.restoPct, 7);
  assert.equal(balanceMasa(linea({ materia_prima_kg: 100, his_ext_kg: 200 })).restoPct! < 0, true);
});

test('rendimiento por día y calibre: deja fuera la harina y marca sin cierre', () => {
  const r = rendimientoPorDia(
    [linea({ dias: [
      { fecha: '2026-12-10', turnos: 1, aprobados: 1, abiertos: 0, provisional: false, envasado_kg: 7000, envasado_unidades: 140, llenado_kg: 0,
        materia_prima_kg: 10_000, soya_kg: 10_000, aditivos_kg: 0, his_ext_kg: 1500, descarte_kg: 0, reproceso_kg: 0, rendimiento_pct: 70,
        semaforo: null, disponibilidad_pct: 90, desempeno_pct: null, calidad_pct: null, oee: null, parada_min: 0 },
      { fecha: '2026-12-11', turnos: 1, aprobados: 0, abiertos: 0, provisional: true, envasado_kg: 5000, envasado_unidades: 100, llenado_kg: 0,
        materia_prima_kg: 0, soya_kg: 0, aditivos_kg: 0, his_ext_kg: 0, descarte_kg: 0, reproceso_kg: 0, rendimiento_pct: null,
        semaforo: null, disponibilidad_pct: null, desempeno_pct: null, calidad_pct: null, oee: null, parada_min: 0 },
    ] }), linea({ linea_id: 'H', estimado: true })],
    [turno({ productos: [{ producto: 'C-1', presentacion: null, kg: 7000, unidades: 140 }] }),
      turno({ linea_id: 'H', estimado: true, productos: [{ producto: 'Harina', presentacion: null, kg: 1, unidades: 1 }] })],
  );
  assert.deepEqual(r.calibres, ['C-1']);
  assert.equal(r.filas.length, 2);
  assert.equal(r.filas[0]!.sinCierre, true);
  assert.equal(r.filas[1]!.calibres['C-1'], 7000);
});
