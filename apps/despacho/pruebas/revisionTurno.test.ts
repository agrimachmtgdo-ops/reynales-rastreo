import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  balanceSimple, decisionAprobar, duracionCorta, horarioConDuracion, horarioReal, horometroImposible, minutosParadaEnTurno, oeeImposible,
  paradasEnTurno, periodoTurno, producidoTurno, rendimientoPct, rendimientoPorLinea, separarAlertas,
} from '../src/lib/revisionTurno.ts';

// Turno de prueba del 13/12 (harina): abrió 21:42:20, «corrió desde» 21:42:00, cerró 22:03:04 (Bolivia, UTC−4).
const turno = { abierto_en: '2026-12-14T01:42:20Z', marcha_desde: '2026-12-14T01:42:00Z', cerrado_en: '2026-12-14T02:03:04Z' };

test('una sola duración: de «corrió desde» (o la apertura) al cierre', () => {
  const p = periodoTurno(turno);
  assert.equal(p.minutos, 21.1);
  assert.equal(p.horas, 0.35);
  assert.equal(p.enCurso, false);
  assert.equal(periodoTurno({ ...turno, marcha_desde: null }).minutos, 20.7);
  assert.equal(horarioReal(turno), '21:42 a 22:03');
  assert.equal(horarioConDuracion(turno), '21:42 a 22:03 (21 min)');
  const abierto = periodoTurno({ abierto_en: '2026-12-14T01:00:00Z' }, Date.parse('2026-12-14T03:30:00Z'));
  assert.equal(abierto.enCurso, true);
  assert.equal(abierto.minutos, 150);
  assert.equal(horarioReal({ abierto_en: '2026-12-14T01:00:00Z' }), '21:00 a ahora');
  assert.equal(duracionCorta(320), '5 h 20 min');
  assert.equal(duracionCorta(60), '1 h');
});

test('la parada de 21:30 a 21:45 cuenta 3 min dentro del turno', () => {
  const p = periodoTurno(turno);
  const parada = { tipo: 'parada', parada_inicio: '2026-12-14T01:30:00Z', parada_fin: '2026-12-14T01:45:00Z', minutos: 15 };
  assert.equal(minutosParadaEnTurno(parada, p), 3);
  assert.equal(minutosParadaEnTurno({ minutos: 7 }, p), 7, 'sin hora no se puede recortar');
  assert.equal(minutosParadaEnTurno({ parada_inicio: '2026-12-14T01:50:00Z', minutos: 30 }, p), 13, 'sin fin: hasta el cierre');
  const r = paradasEnTurno([parada, { tipo: 'parada', minutos: 5, anulado_en: '2026-12-14T02:00:00Z' }, { tipo: 'nota' }], p);
  assert.deepEqual(r, { minutos: 3, registrados: 15, cantidad: 1, recortadas: true });
});

test('lo producido: al silo en harina, envasado en soya', () => {
  assert.deepEqual(producidoTurno({ llenadoKg: 1190, envasadoKg: 0 }, true), { kg: 1190, alSilo: true, texto: 'al silo' });
  assert.deepEqual(producidoTurno({ llenadoKg: 0, envasadoKg: 900 }, false), { kg: 900, alSilo: false, texto: 'envasado' });
  assert.equal(rendimientoPct(1190, 1226.8), 97);
  assert.equal(rendimientoPct(10, 0), null);
  const por = rendimientoPorLinea([
    { lineaId: 'h', nombre: 'Harina', estimado: true, entraKg: 1226.8, producidoKg: 1190 },
    { lineaId: 's', nombre: 'Soya', estimado: false, entraKg: 1000, producidoKg: 750 },
    { lineaId: 's', nombre: 'Soya', estimado: false, entraKg: 1000, producidoKg: 800 },
    { lineaId: 'x', nombre: 'Vacía', estimado: false, entraKg: 0, producidoKg: 0 },
  ]);
  assert.deepEqual(por.map((x) => [x.nombre, x.pct]), [['Harina', 97], ['Soya', 77.5]]);
});

test('balance: entró 1.227 = al silo 1.190 + merma 40 + diferencia −3 kg (−0,2 %), en verde', () => {
  const b = balanceSimple({ entraKg: 1226.8, salidaKg: 1190, mermaKg: 40, toleranciaPct: 3 });
  assert.equal(b.diferenciaKg, -3.2);
  assert.equal(b.diferenciaPct, -0.3);
  assert.equal(b.semaforo, 'verde');
  assert.equal(balanceSimple({ entraKg: 1000, salidaKg: 940, mermaKg: 20, toleranciaPct: 3 }).semaforo, 'ambar');
  assert.equal(balanceSimple({ entraKg: 1000, salidaKg: 900, mermaKg: 20, toleranciaPct: 3 }).semaforo, 'rojo');
  assert.equal(balanceSimple({ entraKg: 0, salidaKg: 10, mermaKg: 0, toleranciaPct: 3 }).semaforo, 'gris');
});

test('horómetro mayor que el turno y OEE sobre 100 %: datos imposibles', () => {
  const lect = [{ nombre: 'Extrusora - 1', apertura: 1250, cierre: 1251 }, { nombre: 'Extrusora - 2', apertura: 980, cierre: 980.7 }, { nombre: 'Molino', apertura: 5, cierre: null }];
  // Tolerancia por defecto 30 min (la del control del cierre): 1,0 h en 21 min es imposible; 0,7 h no.
  assert.deepEqual(horometroImposible(lect, 21), [{ nombre: 'Extrusora - 1', horas: 1 }]);
  assert.deepEqual(horometroImposible(lect, 21, 10), [{ nombre: 'Extrusora - 1', horas: 1 }, { nombre: 'Extrusora - 2', horas: 0.7 }]);
  assert.deepEqual(horometroImposible(lect, 45), []);
  assert.equal(oeeImposible({ disponibilidad_pct: 85.7, desempeno_pct: 197.5, calidad_pct: 96.7 }), true);
  assert.equal(oeeImposible({ disponibilidad_pct: 90, desempeno_pct: 100, calidad_pct: 99 }), false);
  assert.equal(oeeImposible({ imposible: true }), true);
  assert.equal(oeeImposible(null), false);
});

test('aprobar: con un punto en rojo que bloquea no aprueba nadie, tampoco el administrador', () => {
  const rojas = [{ clave: 'aprobar_horometro_imposible', texto: 'Horómetro mayor que el turno', nivel: 'rojo' as const, bloquea: true }];
  const base = { cerrado: true, correccion: false, porDia: false, apruebaTurnos: true, esAdmin: true, propio: true, rojas };
  const d = decisionAprobar(base);
  assert.equal(d.puede, false);
  assert.match(d.razon ?? '', /1 punto en rojo/);
  const sinBloqueo = [{ ...rojas[0], bloquea: false }];
  assert.deepEqual(decisionAprobar({ ...base, rojas: sinBloqueo }), { muestra: true, puede: true, pideMotivo: true, razon: null });
  assert.equal(decisionAprobar({ ...base, rojas: sinBloqueo, propiaSinRojas: true }).puede, false, 'aprobación propia solo sin alertas rojas');
  assert.equal(decisionAprobar({ ...base, rojas: [], esAdmin: false }).puede, false, 'producción no aprueba lo que registró');
  assert.deepEqual(decisionAprobar({ ...base, rojas: [], propio: false, esAdmin: false }), { muestra: true, puede: true, pideMotivo: false, razon: null });
  assert.equal(decisionAprobar({ ...base, porDia: true }).muestra, false);
  const s = separarAlertas([...rojas, { clave: 'turno_duracion_min_h', texto: 'El turno duró 0,35 h', nivel: 'aviso' }, { clave: 'vieja', texto: 'sin nivel' }]);
  assert.equal(s.rojas.length, 1);
  assert.equal(s.bloquean.length, 1);
  assert.equal(s.avisos.length, 2);
});

test('J2c: lo registró el supervisor → lo aprueba gerencia', () => {
  const b = { cerrado: true, correccion: false, porDia: false, apruebaTurnos: true, esAdmin: false, propio: false, rojas: [] };
  assert.equal(decisionAprobar({ ...b, porSupervisor: true }).puede, false);
  assert.match(decisionAprobar({ ...b, porSupervisor: true }).razon ?? '', /gerencia/);
  const g = decisionAprobar({ ...b, apruebaTurnos: false, porSupervisor: true, esGerencia: true });
  assert.deepEqual([g.muestra, g.puede], [true, true]);
  assert.equal(decisionAprobar({ ...b, apruebaTurnos: false, esGerencia: true }).muestra, false, 'gerencia no ve la decisión de los demás turnos');
  assert.equal(decisionAprobar({ ...b, porSupervisor: true, esAdmin: true }).puede, true);
});
