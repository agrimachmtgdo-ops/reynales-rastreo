import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agrupar, cuadro, cuenta, hhParadas, horarioCorto, lecturaSemana, lunes, tonoHhT, totales, type TurnoManoObra } from '../src/lib/manoObra.ts';

const H = { M: ['hm', 'Mañana - SG', 1, '03:00', '11:00'], T: ['ht', 'Tarde - SG', 2, '11:00', '19:00'], N: ['hn', 'Noche - SG', 3, '19:00', '03:00'] } as const;
let i = 0;
function turno(fecha: string, h: keyof typeof H, equipo: string | null, kg: number, extra: Partial<TurnoManoObra> = {}): TurnoManoObra {
  const [hid, hn, ho, hi, hf] = H[h];
  i += 1;
  return {
    turno_id: `t${i}`, fecha, estado: 'aprobado', linea_id: 'l', linea: 'Soya', estimado: false,
    horario_id: hid, horario: hn, horario_orden: ho, hora_inicio: hi, hora_fin: hf, turno_h: 8,
    equipo_id: equipo, equipo: equipo ? `Grupo ${equipo}` : null, jefe: equipo ? `Jefe ${equipo}` : null,
    personas: equipo ? 2 : 0, hh: equipo ? 16 : 0, reemplazos: 0, kg, bolsas: Math.round(kg / 50),
    paradas_min: 0, paradas: [], costo: equipo ? 240 : null, costo_completo: equipo ? true : null, ...extra,
  };
}

test('Solo cuentan los turnos con personal y producción', () => {
  assert.equal(cuenta(turno('2026-12-18', 'M', '1', 10000)), true);
  assert.equal(cuenta(turno('2026-12-18', 'M', null, 10000)), false);
  assert.equal(cuenta(turno('2026-12-18', 'M', '1', 0)), false);
});

test('Totales: HH/t, HH por bolsa, costo por tonelada y t por hora efectiva', () => {
  const ts = [
    turno('2026-12-18', 'M', '1', 10000, { paradas_min: 60 }),
    turno('2026-12-18', 'T', '2', 6000),
    turno('2026-12-18', 'N', null, 9000),
  ];
  const t = totales(ts, true);
  assert.equal(t.turnos, 3);
  assert.equal(t.contados, 2);
  assert.equal(t.hh, 32);
  assert.equal(t.kg, 16000);
  assert.equal(t.hhT, 2);
  assert.equal(t.bolsas, 320);
  assert.equal(t.hhBolsa, 0.1);
  assert.equal(t.minBolsa, 6);
  assert.equal(t.costo, 480);
  assert.equal(t.costoT, 30);
  assert.equal(t.costoCompleto, true);
  assert.equal(t.tHoraEfectiva, 1.07); // 16 t ÷ (16 h − 1 h)
  assert.equal(totales(ts, false).costo, null);
  assert.equal(totales([turno('2026-12-18', 'M', '1', 8000, { costo_completo: false })], true).costoCompleto, false);
});

test('Agrupar por equipo deja «Sin equipo» al final; por turno, el más nuevo primero', () => {
  const ts = [turno('2026-12-17', 'M', '2', 8000), turno('2026-12-18', 'M', '1', 8000), turno('2026-12-18', 'T', null, 5000)];
  const eq = agrupar(ts, 'equipo');
  assert.deepEqual(eq.map((f) => f.etiqueta), ['Grupo 1', 'Grupo 2', 'Sin equipo']);
  assert.equal(eq[2]!.hhT, null);
  const tu = agrupar(ts, 'turno');
  assert.equal(tu[0]!.etiqueta, '2026-12-18');
  assert.equal(tu[0]!.horario, 'Tarde');
  const se = agrupar(ts, 'semana');
  assert.equal(se.length, 1);
  assert.equal(se[0]!.clave, '2026-12-14');
});

test('Lunes de la semana y nombre corto del horario', () => {
  assert.equal(lunes('2026-12-20'), '2026-12-14');
  assert.equal(lunes('2026-12-14'), '2026-12-14');
  assert.equal(lunes('2026-12-19'), '2026-12-14');
  assert.equal(horarioCorto('Noche - SG'), 'Noche');
  assert.equal(horarioCorto('HISE-Tarde'), 'Tarde');
});

test('Cuadro equipo × horario y lectura del lunes', () => {
  const ts = [
    turno('2026-12-15', 'M', '1', 10000), turno('2026-12-16', 'M', '1', 10000), // G1 mañana 1,60
    turno('2026-12-15', 'T', '2', 8000), turno('2026-12-16', 'T', '2', 8000), // G2 tarde 2,00
    turno('2026-12-15', 'N', '1', 12800), turno('2026-12-16', 'N', '1', 12800), // G1 noche 1,25
    turno('2026-12-17', 'M', '2', 9000), turno('2026-12-17', 'N', null, 9000),
  ];
  const q = cuadro(ts);
  assert.deepEqual(q.horarios.map((h) => h.nombre), ['Mañana', 'Tarde', 'Noche']);
  assert.deepEqual(q.filas.map((f) => f.equipo), ['Grupo 1', 'Grupo 2']);
  assert.deepEqual(q.filas[0]!.celdas.hm, { hhT: 1.6, n: 2 });
  assert.deepEqual(q.filas[0]!.celdas.ht, { hhT: null, n: 0 });
  assert.deepEqual(q.filas[1]!.celdas.hm, { hhT: 1.78, n: 1 });
  assert.equal(q.filas[0]!.personas, 2);
  assert.equal(q.total.n, 7);
  const l = lecturaSemana(q);
  assert.deepEqual(l.mejorEquipo, { nombre: 'Grupo 1', hhT: q.filas[0]!.total.hhT });
  assert.equal(l.mejorHorario?.nombre, 'Noche');
  assert.equal(l.revisar?.nombre, 'Grupo 2 en la Tarde');
});

test('HH perdidas en paradas: minutos × personas', () => {
  const ts = [
    turno('2026-12-18', 'M', '1', 9000, { paradas: [{ motivo_id: 'a', motivo: 'Cambio de mallas', minutos: 30 }, { motivo_id: 'b', motivo: 'Energía', minutos: 15 }] }),
    turno('2026-12-18', 'T', '2', 9000, { personas: 3, hh: 24, paradas: [{ motivo_id: 'a', motivo: 'Cambio de mallas', minutos: 20 }] }),
    turno('2026-12-18', 'N', null, 9000, { paradas: [{ motivo_id: 'a', motivo: 'Cambio de mallas', minutos: 600 }] }),
  ];
  const p = hhParadas(ts);
  assert.deepEqual(p.filas.map((f) => [f.motivo, f.hh]), [['Cambio de mallas', 2], ['Energía', 0.5]]);
  assert.equal(p.total, 2.5);
  assert.equal(p.pctDeHh, 6.3);
});

test('Semáforo de HH/t: menos es mejor', () => {
  assert.equal(tonoHhT(1.7, 1.75), 'bien');
  assert.equal(tonoHhT(1.9, 1.75), 'atencion');
  assert.equal(tonoHhT(2.0, 1.75), 'bajo');
  assert.equal(tonoHhT(2.0, null), 'neutro');
  assert.equal(tonoHhT(null, 1.75), 'neutro');
});
