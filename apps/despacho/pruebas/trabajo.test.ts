import test from 'node:test';
import assert from 'node:assert/strict';
import { contar, deAlarma, filtrarTrabajo, ordenarTrabajo, responsable, type Pendiente } from '../src/lib/trabajo.ts';
import { comprobacion } from '../src/lib/comprobacion.ts';
import type { Alarma } from '../src/lib/alarmas.ts';

const alarma = (x: Partial<Alarma>): Alarma => ({
  id: '1', tipo: 'sin_contacto', ref_id: 'r', nivel: 'urgente', area: 'misiones', titulo: 'Camión sin contacto', detalle: null, quien: null, enlace: '/misiones/1', estado: 'abierta',
  desde: '2026-12-22T10:00:00Z', creada_en: '2026-12-22T10:00:00Z', tomada_por: null, tomada_en: null, tomada_nombre: null, pospuesta_hasta: null, resuelta_en: null, resuelta_como: null, escalada_en: null, nivel_origen: null, ...x,
});
const p = (x: Partial<Pendiente>): Pendiente => ({ clave: 'k', titulo: 'T', detalle: null, modulo: 'Finanzas', responsable: 'Usted', porDesignar: false, plazo: null, vencido: false, prioridad: 'media', accion: 'Ver', enlace: '/', mio: false, ...x });
const HOY = '2026-12-22';

test('una función sin titular se muestra por designar y no se asigna a otra persona', () => {
  assert.deepEqual(responsable('Calidad'), { responsable: 'Calidad, por designar', porDesignar: true });
  assert.equal(deAlarma(alarma({ tipo: 'lote_sin_liberar', nivel: 'resumen', area: 'produccion' }), null).porDesignar, true);
  assert.equal(responsable('Comercial').porDesignar, false);
});
test('alarma escalada = fuera de plazo y prioridad alta; tomada = de quien la tomó', () => {
  const e = deAlarma(alarma({ nivel: 'escalada', escalada_en: '2026-12-22T11:00:00Z' }), null);
  assert.equal(e.vencido, true); assert.equal(e.prioridad, 'alta'); assert.equal(e.responsable, 'Despacho');
  const t = deAlarma(alarma({ tomada_por: 'u1', tomada_nombre: 'Persona 1' }), 'u1');
  assert.equal(t.mio, true); assert.equal(t.responsable, 'Persona 1');
});
test('cada pendiente cuenta en una sola cifra de plazo; sin plazo no cuenta en ninguna', () => {
  const l = [p({ plazo: '2026-12-21', vencido: true }), p({ plazo: HOY }), p({ plazo: '2026-12-29' }), p({ plazo: '2026-12-30' }), p({}), p({ porDesignar: true })];
  assert.deepEqual(contar(l, HOY), { vencidos: 1, hoy: 1, semana: 1, sinResponsable: 1 });
  assert.equal(filtrarTrabajo(l, { f: 'semana' }, HOY).length, 1);
  assert.equal(filtrarTrabajo(l, {}, HOY).length, 6);
});
test('una tarea de hoy a una hora que ya pasó cuenta como vencida, no como de hoy', () => {
  assert.deepEqual(contar([p({ plazo: HOY, vencido: true })], HOY), { vencidos: 1, hoy: 0, semana: 0, sinResponsable: 0 });
});
test('orden: vencido, prioridad, plazo; búsqueda sin tildes', () => {
  const l = ordenarTrabajo([p({ titulo: 'c', prioridad: 'baja' }), p({ titulo: 'b', prioridad: 'alta' }), p({ titulo: 'a', prioridad: 'baja', vencido: true })]);
  assert.deepEqual(l.map((x) => x.titulo), ['a', 'b', 'c']);
  assert.equal(filtrarTrabajo([p({ titulo: 'Camión 02' })], { q: 'camion' }, HOY).length, 1);
});

test('Tesorería: sin extracto ni arqueo no se afirma que no hay diferencia', () => {
  const f = comprobacion([], []);
  assert.deepEqual(f({ id: 'b', clase: 'banco', nombre: 'Banco 01', sin_conciliar: 3 }), { valor: null, diferencia: null, fecha: null, situacion: 'Falta conciliar', tono: 'falta' });
  assert.equal(f({ id: 'c', clase: 'caja', nombre: 'Caja', sin_conciliar: 0 }).situacion, 'Falta contar');
});
test('Tesorería: usa la última conciliación cerrada con extracto y el último arqueo vigente', () => {
  const k = (mes: string, cerrada: string | null, e: number | null) => ({ cuenta_id: 'b', mes, saldo_extracto: e, saldo_sistema: 100, diferencia: e === null ? null : 100 - e, cerrada_en: cerrada });
  const a = (fecha: string, estado: string, contado: number) => ({ caja: 'Caja', fecha, contado, saldo_sistema: 50, diferencia: contado - 50, estado });
  const f = comprobacion([k('2026-10-01', '2026-11-03', 100), k('2026-11-01', '2026-12-03', 90), k('2026-12-01', null, 80)], [a('2026-12-10', 'cuadra', 50), a('2026-12-20', 'rechazado', 10), a('2026-12-15', 'por_aprobar', 45)]);
  assert.deepEqual(f({ id: 'b', clase: 'banco', nombre: 'x', sin_conciliar: 0 }), { valor: 90, diferencia: 10, fecha: '2026-11-30', situacion: 'Conciliada', tono: 'ok' });
  assert.deepEqual(f({ id: 'c', clase: 'caja', nombre: 'Caja', sin_conciliar: 0 }), { valor: 45, diferencia: -5, fecha: '2026-12-15', situacion: 'Diferencia por aprobar', tono: 'falta' });
});
