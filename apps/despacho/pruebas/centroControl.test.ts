import { test } from 'node:test';
import assert from 'node:assert/strict';
import { duracionParada, duracionParadaS, estadoTurnoParada, numerarExtrusoras, paradasVisibles, relojDeFila, resumenParadas, type ParadaIot } from '../src/lib/centroControl.ts';
import { arranquesDesdeMinutos, cuentaEnVivo, duracion, estadoVivo, fechaHoraLaPaz, horas, horaLaPaz, numero, proximoServicio, reloj, tiempoEnEstado, valor, vistaEstado } from '../src/lib/centroControl.ts';

test('estado: sin señal manda sobre el último estado', () => {
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 10 }).clave, 'operando');
  assert.equal(vistaEstado({ state: 'STOPPED', edad_s: 30 }).clave, 'detenida');
  assert.equal(vistaEstado({ state: 'FAULT', edad_s: 0 }).clave, 'falla');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 45 }).clave, 'operando');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 46 }).clave, 'sin-senal');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 46 }).texto, 'Sin conexión');
  assert.equal(vistaEstado({ state: 'UNKNOWN', edad_s: 5 }).clave, 'sin-senal');
  assert.equal(vistaEstado({ state: null, edad_s: null }).clave, 'sin-datos');
});

test('duraciones y horas', () => {
  assert.equal(duracion(40), '40 s');
  assert.equal(duracion(12 * 60), '12 min');
  assert.equal(duracion(2 * 3600 + 5 * 60), '2 h 05 min');
  assert.equal(duracion(50 * 3600), '2 d 2 h');
  assert.equal(tiempoEnEstado('2026-12-16T10:00:00Z', new Date('2026-12-16T11:30:00Z')), '1 h 30 min');
  assert.equal(tiempoEnEstado(null, new Date()), null);
  assert.equal(horas(10), '10,0 h');
  assert.equal(horas(null), '—');
  assert.equal(valor(null, 'A'), '—');
  assert.equal(valor(181.4, 'A'), '181 A');
  assert.equal(horaLaPaz('2026-12-16T13:05:09Z'), '09:05:09');
});

test('reloj en vivo: hh:mm:ss y se detiene a los 45 s sin envío', () => {
  assert.equal(reloj(0), '00:00:00');
  assert.equal(reloj(3 * 3600 + 7 * 60 + 9), '03:07:09');
  assert.equal(reloj(26 * 3600 + 190), '26:03:10');
  assert.equal(reloj(null), '—');
  assert.deepEqual(cuentaEnVivo(100, 10, 5), { segundos: 105, conectado: true });
  assert.deepEqual(cuentaEnVivo(100, 10, 35), { segundos: 135, conectado: true });
  assert.deepEqual(cuentaEnVivo(100, 10, 50), { segundos: 135, conectado: false });
  assert.deepEqual(cuentaEnVivo(100, 60, 3), { segundos: 100, conectado: false });
});

test('mantenimiento por horómetro: engrase cada 500 h y aceite cada 1.000 h', () => {
  assert.deepEqual(proximoServicio(14.9, 500), { proximoH: 500, faltanH: 485.1, avancePct: 3, pronto: false });
  assert.deepEqual(proximoServicio(14.9, 1000)?.proximoH, 1000);
  assert.equal(proximoServicio(500, 500)?.proximoH, 1000);
  assert.equal(proximoServicio(455, 500)?.pronto, true);
  assert.equal(proximoServicio(449, 500)?.pronto, false);
  assert.equal(proximoServicio(1950, 1000)?.faltanH, 50);
  assert.equal(proximoServicio(null, 500), null);
});

test('arranques del día desde el resumen por minuto', () => {
  const m = (muestras: number, marcha: number) => ({ muestras, muestras_marcha: marcha });
  assert.equal(arranquesDesdeMinutos([], false), 0);
  assert.equal(arranquesDesdeMinutos([m(12, 0), m(12, 5), m(12, 12)], false), 1);
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(12, 12)], true), 0);
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(12, 4), m(12, 0), m(12, 6), m(12, 12)], true), 1);
  assert.equal(arranquesDesdeMinutos([m(12, 12)], false), 1);
  // Minutos sin datos no cambian el estado.
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(0, 0), m(12, 12)], false), 1);
});

test('estado en vivo de una fila', () => {
  const base = { state: 'RUNNING' as const, edad_s: 5, enEstadoS: 100, marchaHoyS: 3600 };
  const a = estadoVivo(base, 10);
  assert.equal(a.vista.clave, 'operando');
  assert.equal(a.enEstadoS, 110);
  assert.equal(a.marchaHoyS, 3610);
  assert.equal(a.edadS, 15);
  const b = estadoVivo(base, 60);
  assert.equal(b.vista.clave, 'sin-senal');
  assert.equal(b.enEstadoS, 140);
  assert.equal(estadoVivo({ ...base, state: 'STOPPED' }, 10).marchaHoyS, 3600);
  assert.equal(estadoVivo({ ...base, marchaHoyS: null, horas_hoy: 0.5 }, 0).marchaHoyS, 1800);
});

test('fecha y números en español', () => {
  assert.equal(fechaHoraLaPaz(Date.parse('2026-12-16T14:04:12Z')), 'Mié 16 dic 2026 · 10:04:12');
  assert.equal(numero(4782), '4.782');
  assert.equal(numero(14.94, 1), '14,9');
});

// Paradas del turno (cambio 1, aprobado por Ronald el 16-dic-2026): toda parada de 1 minuto o más.

const T0 = Date.parse('2026-12-16T15:45:22Z');
function parada(o: Partial<ParadaIot>): ParadaIot {
  return {
    id: 'p', equipo_id: 'e1', inicio: new Date(T0).toISOString(), fin: null, con_falla: false, motivo_id: null, motivo: null,
    nota: null, evento_turno_id: null, evento_anulado: false, turno_aviso: null, ...o,
  };
}

test('duración de una parada: cerrada por su fin, abierta hasta ahora', () => {
  assert.equal(duracionParadaS(parada({ fin: new Date(T0 + 235_000).toISOString() }), T0 + 999_999), 235);
  assert.equal(duracionParadaS(parada({}), T0 + 90_000), 90);
  assert.equal(duracionParada(235), '3 min 55 s');
  assert.equal(duracionParada(60), '1 min');
});

test('se ven las paradas de 1 minuto o más, la más reciente primero', () => {
  const corta = parada({ id: 'a', fin: new Date(T0 + 50_000).toISOString() });
  const larga = parada({ id: 'b', inicio: new Date(T0 + 840_000).toISOString(), fin: new Date(T0 + 1_075_000).toISOString() });
  const justa = parada({ id: 'c', inicio: new Date(T0 + 100_000).toISOString(), fin: new Date(T0 + 160_000).toISOString() });
  assert.deepEqual(paradasVisibles([corta, justa, larga], T0 + 2_000_000).map((p) => p.id), ['b', 'c']);
});

test('resumen por extrusora: cantidad y tiempo parado', () => {
  const l = [
    parada({ id: 'a', fin: new Date(T0 + 60_000).toISOString() }),
    parada({ id: 'b', inicio: new Date(T0 + 840_000).toISOString(), fin: new Date(T0 + 1_075_000).toISOString() }),
    parada({ id: 'c', equipo_id: 'e2', fin: new Date(T0 + 600_000).toISOString() }),
  ];
  assert.deepEqual(resumenParadas(l, 'e1', T0 + 2_000_000), { cantidad: 2, segundos: 295 });
  assert.deepEqual(resumenParadas(l, 'e3', T0), { cantidad: 0, segundos: 0 });
});

test('estado frente al turno', () => {
  assert.equal(estadoTurnoParada(parada({})).texto, 'Motivo por asignar');
  assert.equal(estadoTurnoParada(parada({ motivo_id: 'm' })).clave, 'al-terminar');
  assert.equal(estadoTurnoParada(parada({ motivo_id: 'm', fin: 'x', evento_turno_id: 'ev' })).clave, 'en-turno');
  assert.equal(estadoTurnoParada(parada({ motivo_id: 'm', fin: 'x', evento_turno_id: 'ev', evento_anulado: true, turno_aviso: 'Se anuló en el turno.' })).texto, 'Se anuló en el turno.');
  assert.equal(estadoTurnoParada(parada({ motivo_id: 'm', fin: 'x' })).clave, 'pendiente');
});

test('número de extrusora: el de su nombre, no el orden de la lista', () => {
  const l = numerarExtrusoras([{ nombre: 'Extrusora - 2' }, { nombre: 'Extrusora - 1' }]);
  assert.deepEqual(l.map((e) => [e.nombre, e.n]), [['Extrusora - 1', 1], ['Extrusora - 2', 2]]);
  // Sin número o repetido: toma el primero libre.
  const m = numerarExtrusoras([{ nombre: 'Extrusora - 2' }, { nombre: 'Extrusora nueva' }, { nombre: 'Otra - 2' }]);
  assert.deepEqual(m.map((e) => [e.nombre, e.n]), [['Extrusora nueva', 1], ['Extrusora - 2', 2], ['Otra - 2', 3]]);
});

test('reloj de la fila: lo de la base más lo transcurrido, hasta 45 s', () => {
  const base = { state: 'RUNNING' as const, captured_at: '2026-12-16T14:00:00Z', estado_desde: '2026-12-16T13:00:00Z', marcha_hoy_s: 7_200 };
  assert.deepEqual(relojDeFila({ ...base, edad_s: 10 }), { enEstadoS: 3_610, marchaHoyS: 7_210 });
  // Tras un corte largo no suma horas: el reloj se detiene a los 45 s.
  assert.deepEqual(relojDeFila({ ...base, edad_s: 3_600 }), { enEstadoS: 3_645, marchaHoyS: 7_245 });
  // Detenida: la marcha de hoy no crece.
  assert.equal(relojDeFila({ ...base, state: 'STOPPED', edad_s: 10 }).marchaHoyS, 7_200);
  // Base sin la columna nueva: sin marcha (la pantalla usa horas_hoy).
  assert.equal(relojDeFila({ ...base, marcha_hoy_s: undefined, edad_s: 10 }).marchaHoyS, null);
});
