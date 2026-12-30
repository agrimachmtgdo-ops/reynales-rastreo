import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  ESTADO_HIS, PESTANA_DE, accionesPosibles, agruparControles, destinoDe, detenidaSinRegistro, estadoMaquina, estimarProduccion, leerIngrediente, instanteDe, lineaDetenida, marchaConCola, minutosDe, PLANTILLAS_CONTROL, produccionPorMaquina, proximaLectura, rangoTexto,
  relojParaCierre, relojYApertura, resumenMuestra, silosDeConsumo, sinCantidades, textoHeredado, type AccionMarcha, type ControlOp, type ControlTurno, type EquipoOp, type LecturaOp, type Marcha,
} from '../src/lib/operacionTurno.ts';

// Hora de La Paz (UTC−4) del 05/01/2027.
const h = (t: string) => new Date(`2027-01-05T${t}:00-04:00`).toISOString(), ms = (t: string) => Date.parse(h(t));
let n = 0;
const m = (equipo_id: string, accion: AccionMarcha, t: string, extra: Partial<Marcha> = {}): Marcha => ({
  uid: `u${++n}`, equipo_id, equipo: equipo_id, accion, ocurrido_en: h(t), motivo: null, motivo_id: null, parada_tipo: null, nota: null, corrige_uid: null, antes_en: null, antes_accion: null, justificacion: null,
  registrado_en: h(t), por: 'Cuenta ficticia', anulado_en: null, anulado_por: null, motivo_anulacion: null, ...extra,
});
const eq = (id: string, cap: number | null = 1000): EquipoOp => ({ id, nombre: id, capacidad_kg_h: cap, medidor_energia: false, recibida_en: null });

test('marcha: cada máquina suma sus horas y lo anulado no cuenta', () => {
  const x = [m('E1', 'inicio', '08:00'), m('E1', 'parada', '09:00'), m('E1', 'reanudacion', '09:30'), m('E1', 'fin', '10:30'), m('E1', 'inicio', '06:00', { anulado_en: h('08:10') }), m('E2', 'continua', '08:00')];
  assert.deepEqual(minutosDe(x, 'E1', ms('12:00')), { marcha: 120, parada: 30 });
  assert.deepEqual(minutosDe(x, 'E2', ms('12:00')), { marcha: 240, parada: 0 });
  assert.equal(estadoMaquina(x, 'E1').estado, 'terminada'); assert.equal(estadoMaquina(x, 'E2').estado, 'marcha');
});
test('marcha: sin registro no es cero', () => {
  assert.equal(minutosDe([], 'E1', ms('12:00')), null); assert.equal(estadoMaquina([], 'E1').estado, 'desconocido'); assert.equal(relojParaCierre([], 'E1', ms('12:00')), null);
});
test('marcha: solo se ofrece lo que la base acepta', () => {
  assert.deepEqual(accionesPosibles('marcha', false, 'inicio'), ['parada', 'fin']); assert.deepEqual(accionesPosibles('parada', false, 'parada'), ['reanudacion', 'fin']);
  assert.equal(accionesPosibles('desconocido', true, null)[0], 'continua'); assert.deepEqual(accionesPosibles('terminada', false, 'entrega'), []);
});
test('entregar en marcha no crea una parada', () => {
  assert.deepEqual(minutosDe([m('E1', 'inicio', '08:00'), m('E1', 'entrega', '14:00')], 'E1', ms('20:00')), { marcha: 360, parada: 0 });
});
test('línea detenida: solo cuando paran todas a la vez, y una sola vez', () => {
  const x = [m('E1', 'inicio', '08:00'), m('E1', 'parada', '09:00'), m('E1', 'reanudacion', '10:00'), m('E2', 'inicio', '08:00'), m('E2', 'parada', '09:30'), m('E2', 'reanudacion', '11:00')];
  const d = lineaDetenida(x, [eq('E1'), eq('E2')], ms('12:00'));
  assert.deepEqual(d, [{ desde: ms('09:30'), hasta: ms('10:00'), abierto: false }]);
  assert.equal(detenidaSinRegistro(d, [], ms('12:00')).length, 1); assert.equal(detenidaSinRegistro(d, [{ inicio: h('09:25'), fin: h('10:00') }], ms('12:00')).length, 0);
  assert.deepEqual(lineaDetenida(x.slice(0, 4), [eq('E1'), eq('E2')], ms('12:00')), []);
});
test('producción estimada: horas declaradas por capacidad; si falta una máquina, no se presenta una parte', () => {
  const x = [m('E1', 'inicio', '08:00'), m('E2', 'inicio', '09:00')];
  assert.deepEqual(estimarProduccion([eq('E1'), eq('E2', 500)], x, 0.8, ms('10:00')), { kg: 2000, falta: null });
  assert.equal(estimarProduccion([eq('E1'), eq('E3')], x, 0.8, ms('10:00')).kg, null); assert.match(estimarProduccion([eq('E1', null)], x, 0.8, ms('10:00')).falta!, /capacidad/);
  assert.equal(estimarProduccion([eq('E1')], x, null, ms('10:00')).kg, null);
});
test('cierre: horas, arranque y parada salen de la marcha y nunca pasan del reloj', () => {
  const x = [m('E1', 'continua', '08:00'), m('E1', 'parada', '09:00'), m('E1', 'reanudacion', '09:20')];
  assert.deepEqual(relojParaCierre(x, 'E1', ms('10:00') + 59_000), { horas: 1.66, arranque: '08:00', parada: '10:00' });
  const y = [m('E1', 'inicio', '08:00', { ocurrido_en: new Date(ms('08:00') + 50_000).toISOString() })]; assert.equal(relojParaCierre(y, 'E1', ms('08:01') + 10_000)!.horas, 0.01);
});
test('ingrediente: sacos, estimado con fundamento y sin respaldo', () => {
  const b = { kg: null, metodo: 'sacos', unidades: 10, peso: 25.5, fundamento: '', silo: 's' };
  const r = leerIngrediente(b); assert.ok(r.ok && r.kg === 255 && r.metodo.unidades === 10);
  assert.equal(leerIngrediente({ ...b, peso: null }).ok, false); assert.equal(leerIngrediente({ ...b, silo: '' }).ok, false); assert.equal(leerIngrediente({ ...b, metodo: 'baldes' }).ok, false);
  assert.equal(leerIngrediente({ ...b, metodo: 'estimado', kg: 40, fundamento: 'a ojo' }).ok, false); assert.equal(leerIngrediente({ ...b, metodo: 'pesado', kg: 40 }).ok, true);
});
test('controles: tres niveles en orden y una justificación resuelve', () => {
  const c = (clave: string, nivel: 'A' | 'B' | 'C', ok: boolean, justificada = false) => ({ clave, nivel, ok, titulo: clave, texto: '', donde: 'proceso', justificable: true, justificacion: justificada ? { motivo: 'x', por: null, en: h('08:00') } : null }) as unknown as ControlTurno;
  const g = agruparControles([c('a', 'A', false), c('d', 'C', true), c('b', 'C', false), c('e', 'C', false, true), c('f', 'B', true)]);
  assert.deepEqual(g.map((x) => [x.nivel, x.faltan]), [['B', 0], ['C', 1], ['A', 1]]); assert.equal(g[1]!.items[0]!.clave, 'b');
});
test('cada control lleva a donde se resuelve', () => {
  const t = { id: 't', linea_id: 'l', fecha: '2027-01-05' };
  assert.deepEqual(destinoDe({ clave: 'relevo', donde: 'relevo' } as never, t, false), { pestana: 'entrega', seccion: 'ot-relevo' });
  for (const [donde, seccion] of [['his_ext', 'ot-his'], ['soya', 'ot-silo'], ['proceso', 'ot-proceso'], ['apertura', 'ot-apertura'], ['maquinas', 'ot-maquinas']] as const) { const d = destinoDe({ clave: 'x', donde } as never, t, false); assert.ok(d && 'pestana' in d && d.seccion === seccion && PESTANA_DE[seccion] === d.pestana); }
  assert.equal(destinoDe({ clave: 'corte_por_regularizar', donde: 'corte' } as never, t, false), null);
  assert.equal(destinoDe({ clave: 'diferencia', donde: 'revision' } as never, t, false), null); assert.deepEqual(destinoDe({ clave: 'diferencia', donde: 'revision' } as never, t, true), { href: '/produccion/turnos/t' });
});
test('controles técnicos: las plantillas no traen límites ni frecuencias', () => {
  assert.equal(PLANTILLAS_CONTROL.length, 7); for (const p of PLANTILLAS_CONTROL) assert.ok(!('minimo' in p) && !('maximo' in p) && !('frecuencia_min' in p));
  assert.equal(rangoTexto({ minimo: null, maximo: null, unidad: 'A' }), 'sin límite aprobado'); assert.equal(rangoTexto({ minimo: 1.5, maximo: 3, unidad: 'A' }), '1,5 a 3 A');
  const c = { id: 'c', frecuencia_min: null, vigente_desde: h('07:00') } as ControlOp; assert.equal(proximaLectura(c, [], h('08:00'), ms('12:00')), null);
  const l = [{ control_id: 'c', ocurrido_en: h('09:00'), anulado_en: null }] as LecturaOp[]; assert.deepEqual(proximaLectura({ ...c, frecuencia_min: 60 }, l, h('08:00'), ms('09:30')), { en: ms('10:00'), vencida: false });
});
test('producto en proceso: lo recibido conserva su procedencia', () => {
  const b = { fundamento: null, ocurrido_en: null, turno_id: 't', turno: 'Noche 04/01/2027', jefe: 'Responsable Dos' };
  assert.equal(textoHeredado({ ...b, kg: 320, metodo: 'estimado' }), '320 kg, estimado con fundamento · Noche 04/01/2027, Responsable Dos'); assert.match(textoHeredado({ ...b, kg: null, metodo: 'sin_medir' }), /^Sin medir/);
  assert.match(textoHeredado({ ...b, kg: 0, metodo: 'vacio' }), /^Vacío confirmado/); assert.match(textoHeredado(null), /no dejó/);
});
test('muestra de sacos: dispersión y diferencia, sin juzgar', () => {
  const r = resumenMuestra([50.2, 49.8, 50.3], 50)!; assert.equal(r.minimo, 49.8); assert.ok(Math.abs(r.desviacion! - 0.2646) < 0.001 && Math.abs(r.diferencia! - 0.1) < 1e-9);
  assert.equal(resumenMuestra([50], null)!.desviacion, null); assert.equal(resumenMuestra([], 50), null);
});
test('consumo: ni silos no autorizados ni descartes para la venta', () => {
  const s = [{ id: 'mp1', lotes: [{ clase: 'materia_prima' }] }, { id: 'mp4', lotes: [{ clase: 'materia_prima' }] }, { id: 'mpx', lotes: [{ clase: 'materia_prima' }] }, { id: 'des', lotes: [{ clase: 'subproducto' }] }, { id: 'ing', lotes: [{ clase: 'aditivo' }] }];
  const l = { silo_materia_prima_id: 'mp1', silos_materia_prima: ['mp1', 'mp4'], silos_aditivos: ['ing'] }, d = new Set(['des']);
  assert.deepEqual(silosDeConsumo(s, 'soya', l, d).map((x) => x.id), ['mp1', 'mp4']); assert.deepEqual(silosDeConsumo(s, 'aditivo', l, d).map((x) => x.id), ['ing']);
});
test('producción por extrusora: horas de marcha, no el tiempo desde la apertura (simulación de Gerencia)', () => {
  // Turno abierto 11:02; las dos extrusoras venían en marcha desde las 11:00, hora de la entrega. A las 17:01 son 6 h 1 min.
  const x = [m('E1', 'continua', '11:00'), m('E2', 'continua', '11:00')], e = [eq('E1'), eq('E2')], p = produccionPorMaquina(e, x, 0.85, ms('17:01'));
  assert.deepEqual(p.map((y) => [y.capacidad, y.efectiva, y.inicio, y.continua, y.marcha_min, y.paradas]), [[1000, 850, h('11:00'), true, 361, 0], [1000, 850, h('11:00'), true, 361, 0]]);
  assert.equal(Math.round(p[0]!.estimada_kg!), 5114); assert.equal(estimarProduccion(e, x, 0.85, ms('17:01')).kg, 10228); // 361 min ÷ 60 × 1.000 × 0,85 × 2
  assert.deepEqual(relojYApertura(x, 'E1', h('11:02'), ms('17:01')), { desde_apertura: 359, marcha: 361, parada: 0, antes: 2, sin_anotar: 0, terminada: 0 });
});
test('producción por extrusora: la diferencia con la apertura siempre cierra, y al cerrar mandan las horas firmadas', () => {
  const x = [m('E1', 'inicio', '08:10'), m('E1', 'parada', '09:00'), m('E1', 'reanudacion', '09:30'), m('E1', 'fin', '10:00'), m('E1', 'inicio', '10:20')], r = relojYApertura(x, 'E1', h('08:00'), ms('11:00'))!;
  assert.deepEqual(r, { desde_apertura: 180, marcha: 120, parada: 30, antes: 0, sin_anotar: 10, terminada: 20 });
  assert.equal(r.desde_apertura, r.marcha + r.parada + r.sin_anotar + r.terminada - r.antes);
  const [p] = produccionPorMaquina([{ ...eq('E1'), horas_cierre: { horas: 2.5, origen: 'manual' } }], x, 0.8, ms('11:00')); assert.equal(p!.estimada_kg, 2000); assert.ok(p!.de_cierre); assert.equal(p!.paradas, 1);
  assert.equal(produccionPorMaquina([eq('E2')], x, 0.8, ms('11:00'))[0]!.estimada_kg, null); assert.equal(relojYApertura(x, 'E2', h('08:00'), ms('11:00')), null);
});
test('continuidad: el minuto de la entrega pertenece a un solo turno', () => {
  const t1 = [m('E1', 'inicio', '08:00'), m('E1', 'entrega', '14:00')], t2 = [m('E1', 'continua', '14:00')];
  const a = produccionPorMaquina([eq('E1')], t1, 0.85, ms('20:00'))[0]!, b = produccionPorMaquina([eq('E1')], t2, 0.85, ms('20:00'))[0]!;
  assert.equal(a.marcha_min! + b.marcha_min!, 720); assert.equal(a.estimada_kg! + b.estimada_kg!, 12 * 850);
});
test('HIS-EXT: cuatro estados con nombre propio y lo pendiente nunca dice cero', () => {
  assert.deepEqual(Object.values(ESTADO_HIS).map((x) => x.titulo), ['Pendiente de declaración', 'Consumo confirmado', 'No se utilizó, confirmado', 'Consumo sin respaldo']);
  assert.match(ESTADO_HIS.pendiente.ayuda, /No equivale a cero/); assert.ok(!Object.values(ESTADO_HIS).some((x) => /\b0 kg/.test(x.titulo + x.ayuda)));
});
test('sin señal: lo anotado en el equipo se ve y permite seguir; lo rechazado no cuenta', () => {
  const x = [m('E1', 'inicio', '08:00')], e = [eq('E1')], it = (uid: string, accion: string, hora: string | null, mas = {}, item = {}) => ({ turnoId: 't', titulo: '', detalle: '', creado: h('10:05'), evento: { uid, tipo: 'op_marcha', equipo_id: 'E1', accion, hora_real: hora, ...mas }, ...item });
  const y = marchaConCola(x, [it('q1', 'parada', '09:30')], e); assert.equal(estadoMaquina(y, 'E1').estado, 'parada'); assert.deepEqual(accionesPosibles('parada', false, 'parada')[0], 'reanudacion'); assert.deepEqual(minutosDe(y, 'E1', ms('10:00')), { marcha: 90, parada: 30 });
  assert.equal(marchaConCola(x, [it('q1', 'parada', '09:30', {}, { error: 'no' })], e), x); assert.equal(marchaConCola(y, [it('q1', 'parada', '09:30')], e), y);
  const c = marchaConCola(x, [it('q2', 'inicio', '08:20', { corrige_uid: x[0]!.uid, justificacion: 'hora' })], e); assert.deepEqual(minutosDe(c, 'E1', ms('10:00')), { marcha: 100, parada: 0 });
  assert.equal(instanteDe('23:50', new Date('2027-01-05T00:10:00-04:00').toISOString()), new Date('2027-01-04T23:50:00-04:00').toISOString());
});
test('conteo ciego: un aviso de la base no deja ver cantidades', () => {
  assert.equal(sinCantidades('Quedan 1.250,5 kg de HIS-EXT para este turno y declara 2000 kg: no alcanza.'), 'Quedan (cantidad oculta por el conteo) de HIS-EXT para este turno y declara (cantidad oculta por el conteo): no alcanza.');
});
