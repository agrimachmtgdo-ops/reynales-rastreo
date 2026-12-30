import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compararParadas, duracionParada, duracionParadaS, numerarExtrusoras, paradasVisibles, relojDeFila, resumenParadas, variacionTexto } from '../src/lib/centroControl.ts';
import type { EquipoIot, ParadaIot, ParadaTurnoIot, TurnoIot } from '../src/lib/centroControl.ts';
import { arranquesDesdeMinutos, cuentaEnVivo, duracion, estadoVivo, fechaHoraLaPaz, horas, horaLaPaz, numero, reloj, tiempoEnEstado, valor, vistaEstado } from '../src/lib/centroControl.ts';
import { faltanHoras } from '../src/lib/mantenimiento.ts';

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

test('mantenimiento con horas del ESP32: lo que falta para el servicio', () => {
  assert.equal(faltanHoras({ cada_horas: 500, horas: 460.04 }), 40);
  assert.equal(faltanHoras({ cada_horas: 1000, horas: 14.9 }), 985.1);
  assert.equal(faltanHoras({ cada_horas: 500, horas: 520 }), 0);
  assert.equal(faltanHoras({ cada_horas: null, horas: 10 }), null);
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
  assert.equal(fechaHoraLaPaz(Date.parse('2026-12-16T14:04:12Z')), 'Mié 16/12/2026 · 10:04:12');
  assert.equal(numero(4782), '4.782');
  assert.equal(numero(14.94, 1), '14,9');
});

// Paradas del turno (cambio 1, aprobado por Ronald el 16-dic-2026): toda parada de 1 minuto o más.

const T0 = Date.parse('2026-12-16T15:45:22Z');
function parada(o: Partial<ParadaIot>): ParadaIot {
  return {
    id: 'p', equipo_id: 'e1', inicio: new Date(T0).toISOString(), fin: null, con_falla: false, ...o,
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

// Comparación ESP32 contra el turno (aprobada por Ronald el 16-dic-2026): aquí no se registra nada.

const iso = (min: number) => new Date(T0 + min * 60_000).toISOString();
const EQ: EquipoIot[] = [{ equipo_id: 'e1', linea_id: 'L', desde_datos: iso(-600) }];
const TURNOS: TurnoIot[] = [{ id: 't1', linea_id: 'L', nombre: 'Mañana', abierto_en: iso(-120), cerrado_en: null }];
function anotada(o: Partial<ParadaTurnoIot>): ParadaTurnoIot {
  return { id: 'a', turno_id: 't1', linea_id: 'L', equipo_id: null, inicio: iso(0), fin: iso(20), minutos: 20, motivo: 'Limpieza', ...o };
}
const esp = (id: string, desde: number, hasta: number | null, o: Partial<ParadaIot> = {}) =>
  parada({ id, inicio: iso(desde), fin: hasta == null ? null : iso(hasta), ...o });
const AHORA = T0 + 300 * 60_000;

test('comparación: misma línea y horas que se cruzan; variación = reportado − ESP32', () => {
  const { filas, totales } = compararParadas([esp('p1', 1, 13)], [anotada({ minutos: 20 })], EQ, TURNOS, AHORA);
  assert.equal(filas.length, 1);
  const f = filas[0];
  assert.equal(f.estado.clave, 'comparada');
  assert.equal(f.esp32S, 720);
  assert.equal(f.reportadoS, 1200);
  assert.equal(f.variacionS, 480);
  assert.equal(f.resaltar, true, '8 min de diferencia se resaltan (5 min o más)');
  assert.deepEqual(f.motivos, ['Limpieza']);
  assert.equal(variacionTexto(480), '+8 min');
  assert.deepEqual(totales.map((t) => [t.nombre, t.esp32S, t.reportadoS, t.variacionS]), [['Mañana', 720, 1200, 480]]);
});

test('comparación: una anotación que cubre dos paradas del ESP32 se compara con su suma', () => {
  const { filas } = compararParadas([esp('p1', 0, 8), esp('p2', 10, 19)], [anotada({ minutos: 20 })], EQ, TURNOS, AHORA);
  assert.equal(filas.length, 1);
  assert.equal(filas[0].esp32S, 17 * 60);
  assert.equal(filas[0].variacionS, 180);
  assert.equal(filas[0].resaltar, false, '3 min no se resaltan');
});

test('comparación: si el jefe nombró otra extrusora, no se junta', () => {
  const { filas } = compararParadas([esp('p1', 0, 15)], [anotada({ equipo_id: 'e2' })], EQ, TURNOS, AHORA);
  assert.deepEqual(filas.map((f) => f.estado.clave), ['no-reportada']);
  assert.equal(filas[0].variacionS, -900);
});

test('comparación: sin pareja, corta, en curso y no marcada por el ESP32', () => {
  const { filas, totales } = compararParadas(
    [esp('larga', 30, 45), esp('corta', 60, 64), esp('abierta', 290, null)],
    [anotada({ id: 'b', inicio: iso(100), fin: iso(112), minutos: 12 }), anotada({ id: 'c', inicio: null, fin: null, minutos: 15 })],
    EQ, TURNOS, AHORA,
  );
  const por = Object.fromEntries(filas.map((f) => [f.clave, f]));
  assert.equal(por['larga'].estado.texto, 'No reportada');
  assert.equal(por['corta'].estado.texto, 'Corta, no se anota en el turno');
  assert.equal(por['corta'].variacionS, null);
  assert.equal(por['abierta'].estado.clave, 'en-curso');
  assert.equal(por['abierta'].fin, null);
  assert.equal(por['turno-b'].estado.texto, 'El ESP32 no la marcó');
  assert.equal(por['turno-b'].variacionS, 720);
  assert.equal(por['turno-c'].estado.clave, 'sin-hora');
  // Totales: no cuentan la anotación sin hora; la corta y la abierta suman tiempo del ESP32 pero no variación.
  assert.deepEqual(totales.map((t) => [t.esp32S, t.reportadoS, t.variacionS]), [[15 * 60 + 4 * 60 + 10 * 60, 720, -900 + 720]]);
});

test('comparación: antes de que el ESP32 mandara datos no se acusa nada', () => {
  const eq = [{ ...EQ[0], desde_datos: iso(50) }];
  const { filas, totales } = compararParadas([], [anotada({})], eq, TURNOS, AHORA);
  assert.equal(filas[0].estado.clave, 'sin-datos');
  assert.deepEqual(totales, []);
});

test('comparación: una anotación de la línea sin extrusora va con la que estaba parada, o con ambas', () => {
  const eq: EquipoIot[] = [...EQ, { equipo_id: 'e2', linea_id: 'L', desde_datos: iso(-600) }];
  const { filas } = compararParadas([esp('p1', 0, 18), esp('q1', 2, 20, { equipo_id: 'e2' })], [anotada({})], eq, TURNOS, AHORA);
  assert.deepEqual(filas.map((f) => [f.equipo_id, f.estado.clave]).sort(), [['e1', 'comparada'], ['e2', 'comparada']]);
  const solo = compararParadas([esp('p1', 0, 18)], [anotada({})], eq, TURNOS, AHORA).filas;
  assert.deepEqual(solo.map((f) => [f.equipo_id, f.estado.clave]), [['e1', 'comparada']]);
});

test('comparación: parada fuera de turno y de una línea sin ESP32', () => {
  const { filas, totales } = compararParadas([esp('p1', -200, -180)], [anotada({ linea_id: 'OTRA', id: 'x' })], EQ, TURNOS, AHORA);
  assert.equal(filas.length, 1, 'la anotación de una línea sin ESP32 no aparece');
  assert.equal(filas[0].turno_id, null);
  assert.equal(totales[0].nombre, 'Fuera de turno');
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

import { cortesDeSenal, desdeTrasCorte, duracionCorteS, type MinutoIot } from '../src/lib/centroControl.ts';

const min = (hhmm: string, hmin: number | null = null, hmax: number | null = hmin): MinutoIot =>
  ({ minuto: `2026-12-17T${hhmm}:00.000Z`, horometro_s_min: hmin, horometro_s_max: hmax });
const T = (hhmm: string) => Date.parse(`2026-12-17T${hhmm}:00.000Z`);

test('cortes de señal: un hueco de 2 min o más es un corte; con horómetro atrás, reinicio', () => {
  const c = cortesDeSenal('e1', [min('18:36', 148790, 148805), min('23:59', 148770, 148800)], null, T('23:59') + 30_000);
  assert.equal(c.length, 1);
  assert.equal(c[0].inicio, '2026-12-17T18:37:00.000Z');
  assert.equal(c[0].fin, '2026-12-17T23:59:00.000Z');
  assert.equal(c[0].reinicio, true);
});

test('cortes de señal: un hueco menor de 2 min no cuenta; sin horómetro atrás no hay reinicio', () => {
  assert.deepEqual(cortesDeSenal('e1', [min('10:00', 100), min('10:02', 220)], null, T('10:02') + 30_000), []);
  const c = cortesDeSenal('e1', [min('10:00', 100), min('10:03', 280)], null, T('10:03') + 30_000);
  assert.equal(c.length, 1);
  assert.equal(c[0].reinicio, false);
  assert.equal(duracionCorteS(c[0], 0), 120);
});

test('cortes de señal: si ya no llegan datos, el corte sigue abierto; cuenta el último minuto de antes de hoy', () => {
  const abierto = cortesDeSenal('e1', [min('10:00')], null, T('10:03') + 1);
  assert.equal(abierto.length, 1);
  assert.equal(abierto[0].fin, null);
  const desdeAyer = cortesDeSenal('e1', [min('04:30')], min('03:50'), T('04:30') + 20_000);
  assert.equal(desdeAyer.length, 1);
  assert.equal(desdeAyer[0].inicio, '2026-12-17T03:51:00.000Z');
});

test('reloj «Desde» tras un corte: vuelve a contar desde el fin del último corte si el estado empezó antes', () => {
  const cortes = [{ fin: '2026-12-18T00:26:56.000Z' }, { fin: null }];
  assert.equal(desdeTrasCorte('2026-12-17T12:54:56.000Z', cortes), '2026-12-18T00:26:56.000Z');
  assert.equal(desdeTrasCorte('2026-12-18T01:00:00.000Z', cortes), null);
  assert.equal(desdeTrasCorte('2026-12-17T12:54:56.000Z', [{ fin: null }]), null);
});

import { consignaSimulada, kgPorHora, puntosMaquina, tramosDelDia, ventanaTurno } from '../src/lib/maquina.ts';

test('vista de la extrusora: sin medidor ni sensor, nada se inventa; la marcha es real si el dato es de hace 45 s o menos', () => {
  const f = { state: 'RUNNING', edad_s: 10, captured_at: '2026-12-19T16:00:00Z', horas_total: 41.3, dispositivo: 'EXT-001', marchaHoyS: 3600 };
  const p = puntosMaquina(f, null);
  assert.equal(p.length, 7);
  assert.equal(p.find((x) => x.clave === 'motor')?.estado, 'real');
  for (const clave of ['cuerpo', 'alimentador', 'motor-alimentador', 'descarga']) assert.equal(p.find((x) => x.clave === clave)?.estado, 'no-disponible');
  assert.ok(p.find((x) => x.clave === 'motor')!.mediciones.slice(1).every((m) => m.estado === 'no-disponible'));
  assert.equal(puntosMaquina({ ...f, edad_s: 300 }, null).find((x) => x.clave === 'motor')?.estado, 'desactualizado');
  assert.equal(puntosMaquina(null, null).find((x) => x.clave === 'general')?.estado, 'no-disponible');
});

test('producción de la línea: kg envasados (sacos contados) ÷ horas del turno; sin envasado no hay número', () => {
  const prod = { turno: 'Mañana', linea: 'Harina integral', kgEnvasado: 10200, sacos: 204, horasTurno: 6, inicio: '', fin: '' };
  assert.equal(kgPorHora(prod), 1700);
  assert.equal(kgPorHora({ kgEnvasado: 0, horasTurno: 5 }), null);
  assert.equal(kgPorHora({ kgEnvasado: 500, horasTurno: 0.05 }), null);
  const d = puntosMaquina(null, prod).find((x) => x.clave === 'descarga')!;
  assert.equal(d.estado, 'real');
  assert.equal(d.resumen, '1.700 kg/h línea');
  assert.equal(puntosMaquina(null, { ...prod, kgEnvasado: 0, sacos: 0 }).find((x) => x.clave === 'descarga')!.estado, 'no-disponible');
});

test('horario del turno en hora de La Paz, también cuando cruza la medianoche', () => {
  const m = ventanaTurno('2026-12-18', '03:00:00', '15:00:00');
  assert.equal(new Date(m.inicioMs).toISOString(), '2026-12-18T07:00:00.000Z');
  assert.equal(new Date(m.finMs).toISOString(), '2026-12-18T19:00:00.000Z');
  const t = ventanaTurno('2026-12-18', '15:00', '03:00');
  assert.equal(new Date(t.finMs).toISOString(), '2026-12-19T07:00:00.000Z');
});

test('horas del ESP32 desde la instalación: no cuentan las horas de pruebas que traía', () => {
  const f = { state: 'RUNNING', edad_s: 5, captured_at: '2026-12-20T09:00:00Z', horas_total: 98, dispositivo: 'EXT-001', horasDesdeInstalacion: 83.1, horasPrevias: 14.9 };
  const g = puntosMaquina(f, null).find((x) => x.clave === 'general')!;
  assert.equal(g.resumen, horas(83.1));
  assert.match(g.mediciones[1]!.nota ?? '', /14,9 h de pruebas/);
});

test('línea de tiempo: minutos de marcha y parada se juntan; los huecos son «sin señal»', () => {
  const d = Date.parse('2026-12-19T04:00:00Z');
  const m = (min: number, marcha: number) => ({ minuto: new Date(d + min * 60_000).toISOString(), muestras: 12, muestras_marcha: marcha });
  const t = tramosDelDia([m(0, 12), m(1, 12), m(2, 0), m(10, 12)], d, d + 11 * 60_000 + 30_000);
  assert.deepEqual(t.map((x) => [x.tipo, (x.finMs - x.inicioMs) / 60_000]), [['marcha', 2], ['parada', 1], ['sin-senal', 7], ['marcha', 1.5]]);
  const corto = tramosDelDia([m(0, 12), m(2, 12)], d, d + 3 * 60_000);
  assert.deepEqual(corto.map((x) => x.tipo), ['marcha'], 'un hueco de 1 min no es «sin señal»');
  const abierto = tramosDelDia([m(0, 12)], d, d + 10 * 60_000);
  assert.equal(abierto[abierto.length - 1]!.tipo, 'sin-senal');
});

test('variador en simulación: la consigna queda en 0–50 Hz y a 0,1 Hz', () => {
  assert.equal(consignaSimulada(51), 50);
  assert.equal(consignaSimulada(-3), 0);
  assert.equal(consignaSimulada(32.47), 32.5);
  assert.equal(consignaSimulada(Number.NaN), 0);
});

import { conLecturaValida, estadoMedidor } from '../src/lib/centroControl.ts';
import { medicionesMotor } from '../src/lib/maquina.ts';

test('analizador: sin tensión (medidor sin conectar) no muestra 0 A como real; sin lectura no inventa nada', () => {
  const base = { equipo_id: 'e', nombre: 'Extrusora - 1', potencia_kw: 110, capacidad_kg_h: 1000, dispositivo: 'EXT-001', firmware: '1.6.0',
    ultimo_contacto: null, captured_at: '2026-12-21T16:00:00Z', received_at: null, state: 'RUNNING' as const, estado_desde: null, edad_s: 5,
    horas_total: 100, horas_hoy: 1, temperatura_c: null, variador_hz: null };
  const sin = conLecturaValida({ ...base, corriente_a: 0, tension_v: 2.1, potencia_actual_kw: 0, fp: 1 });
  assert.equal(sin.medidor, 'sin-tension');
  assert.equal(sin.corriente_a, null);
  assert.equal(sin.potencia_actual_kw, null);
  assert.equal(estadoMedidor({ corriente_a: null, tension_v: null, potencia_actual_kw: null, fp: null }), 'sin-dato');
  const ok = conLecturaValida({ ...base, corriente_a: 14.08, tension_v: 392.2, potencia_actual_kw: 2.08, fp: 0.217 });
  assert.equal(ok.medidor, 'ok');
  assert.equal(ok.corriente_a, 14.08);

  const m = medicionesMotor(ok, 'real', '2026-12-21T16:00:00Z',
    { analizador: { captured_at: null, estado: 'ok', frecuencia_hz: 49.95, fases_a: [12.4, 15.3, 14.5] }, corrienteNominalA: 216 });
  const v = Object.fromEntries(m.map((x) => [x.nombre.replace(/ \(.*\)$/, ''), x.valor]));
  assert.equal(v['Corriente promedio'], '14,1 A');
  assert.equal(v['Tensión entre fases'], '392 V');
  assert.equal(v['Potencia activa'], '2,1 kW');
  assert.equal(v['Factor de potencia'], '0,22');
  assert.equal(v['Frecuencia'], '49,95 Hz');
  assert.equal(v['Uso de la corriente de placa'], '7 %');
  assert.match(m[0]!.nota ?? '', /12,4 \/ 15,3 \/ 14,5 A/);
  assert.ok(m.every((x) => x.estado === 'real'));

  const s = medicionesMotor(sin, 'real', null);
  assert.equal(s.length, 1);
  assert.equal(s[0]!.estado, 'error');
  assert.equal(s[0]!.valor, '— medidor sin tensión');
  const nada = medicionesMotor({ corriente_a: null, tension_v: null, potencia_actual_kw: null, fp: null, medidor: 'sin-dato' }, 'real', null,
    { analizador: { captured_at: null, estado: 'sin_respuesta', frecuencia_hz: null, fases_a: null } });
  assert.equal(nada[0]!.valor, '— sin lectura del analizador (sin respuesta)');
  assert.equal(nada[0]!.estado, 'no-disponible');

  const motor = puntosMaquina({ ...ok, marchaHoyS: 60 }, null, { corrienteNominalA: 216 }).find((x) => x.clave === 'motor')!;
  assert.equal(motor.resumen, 'En marcha · 14 A · 2,1 kW');
  assert.equal(puntosMaquina(sin, null).find((x) => x.clave === 'motor')!.resumen, 'En marcha');
});

test('línea de tiempo: un hueco corto justo después de medianoche no es «sin señal»', () => {
  const d = Date.parse('2026-12-21T04:00:00Z');
  const m = (min: number) => ({ minuto: new Date(d + min * 60_000).toISOString(), muestras: 12, muestras_marcha: 12 });
  const t = tramosDelDia([m(1), m(2)], d, d + 3 * 60_000);
  assert.deepEqual(t.map((x) => [x.tipo, (x.finMs - x.inicioMs) / 60_000]), [['marcha', 3]]);
  const largo = tramosDelDia([m(5)], d, d + 6 * 60_000);
  assert.deepEqual(largo.map((x) => x.tipo), ['sin-senal', 'marcha']);
});

// INDREY IoT · paso 3 (30-dic-2026): horas desde la puesta en servicio y horas del ESP32 en el cierre del turno.
import { horasDelEsp32 } from '../src/lib/maquina.ts';
import { medidoParaCierre } from '../src/lib/medicionTurno.ts';

test('horas del ESP32: desde la puesta en servicio cuando está validado; si no, desde la instalación y no oficiales', () => {
  assert.deepEqual(horasDelEsp32({ horas_motor: 12.5, horasDesdeInstalacion: 114, horas_total: 120 }), { titulo: 'Horas desde la puesta en servicio', valor: 12.5, oficial: true });
  assert.deepEqual(horasDelEsp32({ horas_motor: null, horasDesdeInstalacion: 114, horas_total: 120 }), { titulo: 'Horas del ESP32 desde la instalación', valor: 114, oficial: false });
  assert.equal(horasDelEsp32(null).valor, null);
});

test('cierre del turno: con medición completa mandan las horas del ESP32; con poca señal, solo el aviso', () => {
  const base = { equipo_id: 'e1', nombre: 'Extrusora - 1', dispositivo: 'EXT-001', marcha_h: 11.78, senal_pct: 100,
    arranque: '2026-12-29T11:00:00Z', parada: '2026-12-29T22:47:00Z', kwh: 897.4, completa: true };
  assert.deepEqual(medidoParaCierre(base), { medido: { horas: 11.78, kwh: 897.4, dispositivo: 'EXT-001' }, horas: 11.78, arranque: '07:00', parada: '18:47' });
  assert.deepEqual(medidoParaCierre({ ...base, completa: false, senal_pct: 91 }), { senalPct: 91, dispositivo: 'EXT-001' });
  assert.deepEqual(medidoParaCierre({ ...base, marcha_h: 0, arranque: null, parada: null, kwh: null }), { medido: { horas: 0, kwh: null, dispositivo: 'EXT-001' }, horas: 0 });
  assert.equal(medidoParaCierre(undefined), null);
});
