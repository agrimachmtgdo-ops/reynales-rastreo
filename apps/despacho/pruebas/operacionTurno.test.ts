import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  accionesPosibles, agruparControles, destinoDe, detenidaSinRegistro, estadoMaquina, estimarProduccion, leerIngrediente, lineaDetenida, minutosDe, PLANTILLAS_CONTROL, proximaLectura, rangoTexto,
  relojParaCierre, resumenMuestra, silosDeConsumo, textoHeredado, type AccionMarcha, type ControlOp, type ControlTurno, type EquipoOp, type LecturaOp, type Marcha,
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
  assert.deepEqual(destinoDe({ clave: 'relevo', donde: 'relevo' } as never, t, false), { pestana: 'entregar', seccion: 'ot-relevo' });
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
