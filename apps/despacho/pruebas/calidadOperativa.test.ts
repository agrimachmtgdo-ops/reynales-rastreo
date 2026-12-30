import test from 'node:test';
import assert from 'node:assert/strict';
import { camposBo, diferencias, filtrarHistorial, instanteBo, ordenarLotes, puntosProceso, situacionEquipo, situacionHora, textoFaltante, valoresEscritos, valoresParaCampos, vigentes, type EquipoProceso, type FilaHistorial, type TurnoProceso } from '../src/lib/calidadOperativa.ts';

const AHORA = Date.parse('2027-01-10T02:00:00-04:00');
const equipo = (x: Partial<EquipoProceso>): EquipoProceso => ({ id: 'a', nombre: 'Extrusora A', arranque: null, parado: false, ultima: null, resultado: null, cuenta_desde: null, ...x });
const turno = (x: Partial<TurnoProceso>): TurnoProceso => ({ id: 't', fecha: '2027-01-09', turno: 'Noche', linea: 'harina', linea_nombre: 'Harina', estado: 'abierto', jefe: null,
  desde: '2027-01-09T22:00:00-04:00', hasta: '2027-01-10T06:00:00-04:00', intervalo: 120, lotes: [], equipos: [], ...x });

test('la hora es la de Bolivia, también después de medianoche', () => {
  assert.equal(instanteBo('2027-01-10', '00:20'), '2027-01-10T00:20:00-04:00');
  assert.deepEqual(camposBo('2027-01-10T03:30:00Z'), { fecha: '2027-01-09', hora: '23:30' });
});

test('hora de la muestra: falta, futura, tardía o a tiempo', () => {
  assert.equal(situacionHora('2027-01-10', '', AHORA), 'falta');
  assert.equal(situacionHora('2027-01-10', '02:05', AHORA), 'futura');
  assert.equal(situacionHora('2027-01-10', '01:40', AHORA), 'ok');
  assert.equal(situacionHora('2027-01-10', '01:20', AHORA), 'tardia');
  assert.equal(situacionHora('2027-01-10', '01:20', AHORA, 60), 'ok');
});

test('cada extrusora lleva su propio plazo; la parada de una no detiene a la otra', () => {
  const a = equipo({ id: 'a', cuenta_desde: '2027-01-09T22:30:00-04:00' });
  const b = equipo({ id: 'b', nombre: 'Extrusora B', cuenta_desde: '2027-01-10T01:00:00-04:00', parado: true });
  const c = equipo({ id: 'c', nombre: 'Extrusora C' });
  assert.deepEqual(situacionEquipo(a, turno({}), AHORA), { tipo: 'atrasado', texto: 'Atrasada 1 h 30 min', minutos: 210 });
  assert.equal(situacionEquipo(b, turno({}), AHORA).tipo, 'parado');
  assert.equal(situacionEquipo(c, turno({}), AHORA).texto, 'Falta declarar el arranque');
  assert.equal(situacionEquipo({ ...b, parado: false }, turno({}), AHORA).texto, 'Próxima en 1 h');
  assert.deepEqual(puntosProceso([turno({ equipos: [b, c, a] })], AHORA).map((p) => p.equipo?.id), ['a', 'c', 'b']);
});

test('la soya para leche tiene un punto de selección, no extrusoras', () => {
  assert.deepEqual(puntosProceso([turno({ linea: 'leche' })], AHORA).map((p) => p.clave), ['t:seleccion']);
});

test('lotes: primero lo observado, después lo más antiguo', () => {
  const l = (id: string, estado: string, fecha: string, abiertas = 0) => ({ id, estado, fecha_produccion: fecha, creado_en: fecha, abiertas });
  assert.deepEqual(ordenarLotes([l('1', 'en_analisis', '2027-01-05'), l('2', 'en_analisis', '2027-01-03'), l('3', 'retenido', '2027-01-09'), l('4', 'en_analisis', '2027-01-08', 1)]).map((x) => x.id), ['4', '3', '2', '1']);
});

test('versiones: las corregidas no son vigentes y se ve el antes y el después', () => {
  assert.deepEqual(vigentes([{ id: '1' }, { id: '2', corrige_id: '1' }]).map((x) => x.id), ['2']);
  assert.deepEqual(diferencias({ h: 12.4, i: 0, x: true }, { h: 12.1, i: null, x: true }, (k) => ({ h: 'Humedad', i: 'Impurezas' })[k] ?? k),
    [{ campo: 'Humedad', antes: '12,4', despues: '12,1' }, { campo: 'Impurezas', antes: '0', despues: 'sin dato' }]);
});

test('vacío no es cero y la coma decimal se conserva', () => {
  const p = [{ id: 'a', tipo: 'numero' as const }, { id: 'b', tipo: 'numero' as const }, { id: 'c', tipo: 'si_no' as const }];
  assert.deepEqual(valoresEscritos(p, { a: '0', b: ' ', c: 'no' }), { a: '0', c: 'false' });
  assert.deepEqual(valoresParaCampos({ a: 0.075, b: 0, c: true }), { a: '0,075', b: '0', c: 'si' });
});

test('historial: busca sin tildes y filtra por estado y responsable', () => {
  const f = (x: Partial<FilaHistorial>): FilaHistorial => ({ clave: 'k', en: '2027-01-01T00:00:00Z', que: 'Rojo fenol', referencia: 'LOTE-A', producto: 'Harina', resultado: 'Adecuado', tono: 'ok', responsable: 'Persona 1', estado: 'Vigente', loteId: null, href: null, ...x });
  const filas = [f({}), f({ clave: 'm', referencia: 'LOTE-B', producto: 'Análisis de soya', estado: 'Corregida', en: '2027-01-02T00:00:00Z' })];
  assert.deepEqual(filtrarHistorial(filas, { q: 'analisis', tipo: '', estado: '', responsable: '' }).map((x) => x.clave), ['m']);
  assert.deepEqual(filtrarHistorial(filas, { q: '', tipo: '', estado: 'Vigente', responsable: '' }).map((x) => x.clave), ['k']);
  assert.deepEqual(filtrarHistorial(filas, { q: '', tipo: '', estado: '', responsable: '' }).map((x) => x.clave), ['m', 'k']);
});

test('un control omitido dice cuánto se trabajó sin prueba y qué no se pudo descontar', () => {
  const f = { tipo: 'omitido' as const, minutos: 300, intervalo: 120, omitidos: 2, paradas_sin_hora: 0, cubierto_en: null };
  assert.equal(textoFaltante(f), '5 h de marcha sin control (se pide cada 2 h): 2 omitidos.');
  assert.match(textoFaltante({ ...f, omitidos: 1, paradas_sin_hora: 40, cubierto_en: '2027-01-10T01:00:00-04:00' }), /1 omitido; hay 40 min de paradas sin hora, que no se descontaron; después se anotó una muestra\.$/);
  assert.match(textoFaltante({ ...f, tipo: 'sin_horario', minutos: null, omitidos: null }), /^Sin arranque declarado/);
});
