import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agregarACola, esFaltaDeSenal, eventoParaEnviar, guardarCola, leerCola, marcarError, pendientesDe, quitarDeCola, type ItemCola,
  MENSAJE_CIERRE_CON_ERROR, esperandoSenal, vaciarCola, limpiarError, esErrorDeSesion, necesitaPin, type EnvioCola,
  MENSAJE_CIERRE_OTRA_CUENTA, esConflicto, estadoDeCola, porInformar,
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

// ---------------------------------------------------------------------------
// C5 · Envío de la cola: lo anotado sin señal se envía una sola vez al volver.
// ---------------------------------------------------------------------------

/** Tableta simulada: almacenamiento en memoria, señal que se prende y apaga, y una base que no duplica por uid. */
function tableta() {
  const mem = new Map<string, string>();
  const a = { getItem: (k: string) => mem.get(k) ?? null, setItem: (k: string, v: string) => { mem.set(k, v); } };
  let senal = false;
  const enBase = new Map<string, number>(); // uid → veces que se registró
  const llamadas: string[] = [];
  const rechazar = new Set<string>();
  const d: EnvioCola = {
    leer: () => leerCola(a),
    quitar: (uid) => { guardarCola(a, quitarDeCola(leerCola(a), uid)); },
    anotarError: (uid, e, pidePin) => { guardarCola(a, marcarError(leerCola(a), uid, e, pidePin)); },
    enLinea: () => senal,
    enviarUno: async (item) => {
      llamadas.push(item.evento.uid);
      await new Promise((r) => setTimeout(r, 1));
      if (!senal) throw new TypeError('Failed to fetch');
      if (rechazar.has(item.evento.uid)) return { ok: false, mensaje: 'La base lo rechazó.' };
      if (!enBase.has(item.evento.uid)) enBase.set(item.evento.uid, 1); // la base ignora el uid repetido
      else enBase.set(item.evento.uid, enBase.get(item.evento.uid)! + 1);
      return { ok: true };
    },
  };
  const anotar = (uid: string, tipo = 'consumo', turnoId = 't1') =>
    guardarCola(a, agregarACola(leerCola(a), { turnoId, evento: { uid, tipo }, creado: '2026-12-11T12:00:00Z', titulo: tipo, detalle: '' } as ItemCola));
  return { a, d, enBase, llamadas, rechazar, anotar, senal: (v: boolean) => { senal = v; } };
}

test('C5: sin señal el registro queda en la cola y no se envía', async () => {
  const t = tableta();
  t.anotar('u-env', 'envasado');
  const r = await vaciarCola(t.d);
  assert.deepEqual(r, { enviados: 0, sinSenal: true });
  assert.equal(esperandoSenal(leerCola(t.a)), 1, 'sigue esperando señal');
  assert.equal(t.enBase.size, 0);
});

test('C5: al volver la señal se envía exactamente una vez', async () => {
  const t = tableta();
  t.anotar('u-env', 'envasado');
  t.anotar('u-tr', 'transferencia');
  await vaciarCola(t.d);
  t.senal(true);
  // Dos avisos a la vez (evento «online» y el reloj de 20 s): un solo envío.
  const [r1, r2] = await Promise.all([vaciarCola(t.d), vaciarCola(t.d)]);
  assert.equal(r1.enviados, 2);
  assert.strictEqual(r1, r2, 'la segunda llamada espera la misma tanda');
  await vaciarCola(t.d); // otra vuelta del reloj: no queda nada
  assert.deepEqual([...t.enBase.values()], [1, 1], 'cada registro llegó una sola vez');
  assert.deepEqual(t.llamadas.filter((u) => u === 'u-env').length, 1);
  assert.equal(leerCola(t.a).length, 0, 'la cola queda vacía');
});

test('C5: si la señal se corta a mitad, lo enviado sale de la cola y lo demás espera en orden', async () => {
  const t = tableta();
  t.anotar('a'); t.anotar('b'); t.anotar('c', 'cierre');
  t.senal(true);
  const original = t.d.enviarUno;
  t.d.enviarUno = async (item) => { if (item.evento.uid === 'b') t.senal(false); return original(item); };
  const r = await vaciarCola(t.d);
  assert.deepEqual(r, { enviados: 1, sinSenal: true });
  assert.deepEqual(leerCola(t.a).map((x) => x.evento.uid), ['b', 'c'], 'el cierre no se adelanta');
  t.d.enviarUno = original;
  t.senal(true);
  await vaciarCola(t.d);
  assert.deepEqual([...t.enBase.keys()], ['a', 'b', 'c']);
  assert.ok([...t.enBase.values()].every((n) => n === 1));
});

test('C5: un cierre no se envía si un registro anterior del turno fue rechazado', async () => {
  const t = tableta();
  t.anotar('malo'); t.anotar('otro-turno', 'consumo', 't2'); t.anotar('cierre-1', 'cierre');
  t.rechazar.add('malo');
  t.senal(true);
  await vaciarCola(t.d);
  const cola = leerCola(t.a);
  assert.equal(cola.find((x) => x.evento.uid === 'malo')?.error, 'La base lo rechazó.');
  assert.equal(cola.find((x) => x.evento.uid === 'cierre-1')?.error, MENSAJE_CIERRE_CON_ERROR);
  assert.ok(!t.enBase.has('cierre-1'), 'el turno no se cerró');
  assert.ok(t.enBase.has('otro-turno'), 'los registros de otro turno sí se envían');
  // Un registro con error no se reintenta solo.
  await vaciarCola(t.d);
  assert.equal(t.llamadas.filter((u) => u === 'malo').length, 1);
});

test('C5: sesión vencida o sin permiso: se detiene sin marcar nada como error', async () => {
  const t = tableta();
  t.anotar('a'); t.anotar('b');
  t.senal(true);
  t.d.enviarUno = async () => ({ ok: false, mensaje: 'La sesión venció', sinSesion: true });
  assert.deepEqual(await vaciarCola(t.d), { enviados: 0, sinSenal: false, sinSesion: true });
  assert.ok(leerCola(t.a).every((x) => !x.error), 'nada queda «No se pudo enviar»');
  t.d.enviarUno = async () => undefined as never; // respuesta inesperada (el servidor devolvió otra cosa)
  assert.equal((await vaciarCola(t.d)).sinSesion, true);
  t.d.enviarUno = async () => { throw new Error('An unexpected response was received from the server.'); };
  assert.equal((await vaciarCola(t.d)).sinSesion, true);
  assert.ok(leerCola(t.a).every((x) => !x.error));
  assert.ok(esErrorDeSesion(new Error('JWT expired')) && esErrorDeSesion('42501') && !esErrorDeSesion(new Error('Sin saldo')));
});

test('C5: firma vencida o sin PIN: el registro espera el PIN y «Reintentar» lo vuelve a enviar en su lugar', async () => {
  const t = tableta();
  t.anotar('env', 'envasado'); t.anotar('cie', 'cierre');
  t.senal(true);
  const original = t.d.enviarUno;
  t.d.enviarUno = async (item) => item.evento.uid === 'env' ? { ok: false, mensaje: 'La firma del jefe venció', pidePin: true } : original(item);
  await vaciarCola(t.d);
  const c = leerCola(t.a);
  assert.equal(c.find((x) => x.evento.uid === 'env')?.pidePin, true);
  assert.ok(!t.enBase.has('cie'), 'el cierre no se adelanta al envasado sin firma');
  t.d.enviarUno = original;
  guardarCola(t.a, limpiarError(leerCola(t.a), 'env'));
  guardarCola(t.a, limpiarError(leerCola(t.a), 'cie'));
  await vaciarCola(t.d);
  assert.deepEqual([...t.enBase.keys()], ['env', 'cie']);
  assert.ok(necesitaPin({ turnoId: 't', evento: { uid: 'x', tipo: 'cierre' }, creado: '', titulo: '', detalle: '' }));
  assert.ok(!necesitaPin({ turnoId: 't', evento: { uid: 'x', tipo: 'envasado', pide_pin: false }, creado: '', titulo: '', detalle: '' }));
});

// Operación de turno (etapa 02): cuenta que anotó, conflictos y aviso a la base.
const op = (uid: string, usuario: string | null, extra: Partial<ItemCola> = {}) => item(uid, 't1', { evento: { uid, tipo: 'op_marcha' }, ...(usuario ? { usuario, usuarioNombre: usuario } : {}), ...extra });
const banco = (inicial: ItemCola[], cuenta: string | null, responder: (x: ItemCola) => ReturnType<EnvioCola['enviarUno']> = async () => ({ ok: true })) => {
  let c = inicial; const pasos: string[] = [];
  const d: EnvioCola = {
    leer: () => c, quitar: (u) => { c = quitarDeCola(c, u); }, anotarError: (u, e, p) => { c = marcarError(c, u, e, p); }, enLinea: () => true, cuenta: async () => cuenta,
    enviarUno: async (x) => { pasos.push(x.evento.uid); return responder(x); }, informar: async () => { pasos.push('informe'); },
  };
  return { d, pasos, cola: () => c };
};
test('operación: lo que anotó otra cuenta espera a esa cuenta', async () => {
  const b = banco([op('a', 'uno'), op('b', 'dos'), op('c', null)], 'dos'); const r = await vaciarCola(b.d);
  assert.equal(r.enviados, 2); assert.deepEqual(b.pasos, ['b', 'c']); assert.deepEqual(b.cola().map((x) => x.evento.uid), ['a']); assert.equal(b.cola()[0]!.error, undefined);
  assert.equal(estadoDeCola(b.cola()[0]!, 'dos', true), 'otra_cuenta');
});
test('operación: sin sesión no se envía ni se marca nada', async () => {
  const b = banco([op('a', 'uno')], null); assert.equal((await vaciarCola(b.d)).sinSesion, true); assert.deepEqual(b.pasos, []); assert.equal(b.cola()[0]!.error, undefined);
});
test('operación: el cierre informa antes y no pasa si otra cuenta dejó registros', async () => {
  const cierre = item('z', 't1', { evento: { uid: 'z', tipo: 'cierre' }, usuario: 'dos' });
  const b = banco([op('a', 'uno'), cierre], 'dos'); await vaciarCola(b.d); assert.equal(b.cola().find((x) => x.evento.uid === 'z')!.error, MENSAJE_CIERRE_OTRA_CUENTA);
  const s = banco([op('b', 'dos'), cierre], 'dos'); await vaciarCola(s.d); assert.deepEqual(s.pasos, ['b', 'informe', 'z']); assert.equal(s.cola().length, 0);
});
test('operación: conflicto distinto de rechazo', () => {
  assert.equal(esConflicto('El turno ya fue recibido por otro jefe.'), true); assert.equal(esConflicto('Escriba los kilos.'), false);
  assert.equal(estadoDeCola(marcarError([op('a', 'uno')], 'a', 'El turno ya fue recibido.')[0]!, 'uno', true), 'conflicto'); assert.equal(estadoDeCola(op('a', 'uno'), 'uno', false), 'guardado');
});
test('operación: se informa solo lo que cambió, también al quedar en cero, y el cierre no se cuenta', () => {
  const c = [op('a', 'uno'), op('b', 'uno'), item('z', 't1', { evento: { uid: 'z', tipo: 'cierre' } })];
  assert.deepEqual(porInformar(c, {}), { t1: 2 }); assert.deepEqual(porInformar(c, { t1: 2 }), {}); assert.deepEqual(porInformar([], { t1: 2 }), { t1: 0 });
});
test('operación: viaja cuándo se anotó y quién, sin tocar la nota', () => {
  const e = eventoParaEnviar(op('a', 'uno')); assert.equal(e.anotado_en, '2027-01-05T13:41:00Z'); assert.equal(e.usuario, 'uno'); assert.equal(e.nota, undefined);
});
