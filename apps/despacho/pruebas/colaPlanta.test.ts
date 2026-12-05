import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agregarACola, esFaltaDeSenal, eventoParaEnviar, guardarCola, leerCola, marcarError, pendientesDe, quitarDeCola, type ItemCola,
} from '../src/lib/colaPlanta.ts';

const memoria = () => { const m = new Map<string, string>(); return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v) }; };
const item = (uid: string, turnoId = 't1', extra: Partial<ItemCola> = {}): ItemCola => ({
  turnoId, evento: { uid, tipo: 'merma', kg: 38 }, creado: '2027-01-05T13:41:00Z', titulo: 'Merma · 38 kg', detalle: 'Polvo', ...extra,
});

test('cola: guarda, no repite el uid, filtra por turno y quita', () => {
  const a = memoria();
  let c = agregarACola([], item('a'));
  c = agregarACola(c, item('a'));
  c = agregarACola(c, item('b', 't2'));
  assert.equal(c.length, 2);
  assert.ok(guardarCola(a, c));
  assert.deepEqual(leerCola(a).map((x) => x.evento.uid), ['a', 'b']);
  assert.equal(pendientesDe(c, 't1').length, 1);
  assert.deepEqual(quitarDeCola(c, 'a').map((x) => x.evento.uid), ['b']);
  assert.equal(marcarError(c, 'b', 'Sin saldo')[1]!.error, 'Sin saldo');
});

test('cola: datos dañados o sin almacenamiento no rompen la tableta', () => {
  const a = memoria();
  a.setItem('reynales.planta.cola.v1', '{no es json');
  assert.deepEqual(leerCola(a), []);
  a.setItem('reynales.planta.cola.v1', JSON.stringify([{ turnoId: 't1' }, item('ok')]));
  assert.equal(leerCola(a).length, 1);
  assert.deepEqual(leerCola(null), []);
  assert.equal(guardarCola(null, []), false);
  assert.equal(guardarCola({ getItem: () => null, setItem: () => { throw new Error('QuotaExceeded'); } }, [item('a')]), false);
});

test('al enviar, la hora real en que se anotó sin señal va en la nota', () => {
  assert.equal(eventoParaEnviar(item('a')).nota, 'Anotado sin señal a las 09:41');
  assert.equal(eventoParaEnviar(item('a', 't1', { evento: { uid: 'a', tipo: 'merma', nota: 'Barrido' } })).nota, 'Barrido · Anotado sin señal a las 09:41');
  assert.equal(eventoParaEnviar(item('a', 't1', { evento: { uid: 'a', tipo: 'nota', nota: 'Cambio de silo' } })).nota, 'Cambio de silo');
  assert.equal(String(eventoParaEnviar(item('a', 't1', { evento: { uid: 'a', tipo: 'merma', nota: 'x'.repeat(499) } })).nota).length, 500);
});

test('falta de señal frente a un rechazo de la base', () => {
  assert.equal(esFaltaDeSenal(new Error('cualquier cosa'), false), true);
  assert.equal(esFaltaDeSenal(new TypeError('Failed to fetch'), true), true);
  assert.equal(esFaltaDeSenal(new TypeError('Load failed'), true), true);
  assert.equal(esFaltaDeSenal(new Error('El silo no alcanza'), true), false);
});
