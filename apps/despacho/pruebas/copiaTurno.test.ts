import { test } from 'node:test';
import assert from 'node:assert/strict';
import { armarCopia, conTurno, cuentaDeLaSesion, leerCopia, marchaDeCopia, puedeRecuperar, CLAVE_COPIA } from '../src/lib/copiaTurno.ts';
import { agregarConfirmado, eventoParaEnviar, vaciarCola, type ItemCola } from '../src/lib/colaPlanta.ts';
import { sinSaldos, type OrigenSoya } from '../src/lib/origenSoya.ts';

const T0 = Date.parse('2027-01-05T12:00:00Z'), iso = (h: number) => new Date(T0 + h * 3_600_000).toISOString();
const marcha = { uid: 'u1', equipo_id: 'E1', equipo: 'Extrusora', accion: 'inicio', ocurrido_en: iso(-2), motivo: 'x', motivo_id: null, parada_tipo: null, nota: 'nota privada', corrige_uid: null, antes_en: null, antes_accion: null, justificacion: null, registrado_en: iso(-2), por: 'Persona Ficticia', anulado_en: null, anulado_por: null, motivo_anulacion: null } as const;
const copia = (vence = iso(3), id = 't1') => armarCopia({
  turno: { id, fecha: '2027-01-05', linea: 'Línea ficticia', nombre: 'Mañana' }, d: { inicio: iso(-4), fin: iso(4), equipos: [{ id: 'E1', nombre: 'Extrusora', capacidad_kg_h: 1000, medidor_energia: false, recibida_en: null }], marcha: [marcha, { ...marcha, uid: 'u2', anulado_en: iso(-1) }] },
  motivos: [{ id: 'm', nombre: 'Atasco', parada_tipo: null }], silos: [{ id: 's', codigo: 'X-1', lotes: [{ id: 'l', codigo: 'L-1', producto: 'Ingrediente', clase: 'aditivo', saldo_kg: 987 } as never] }], vence, ahora: iso(0),
});
// Sesión inventada, con la forma que guarda el navegador.
const b64 = (x: unknown) => Buffer.from(JSON.stringify(x)).toString('base64url');
const sesion = (sub: string) => `base64-${b64({ access_token: `x.${b64({ sub })}.y`, refresh_token: 'r', user: { email: 'ñ@ficticio.test' } })}`;

test('copia del turno: sin PIN, saldos, kilos, notas ni nombres de personas', () => {
  const t = JSON.stringify(copia()); assert.ok(!/pin|987|saldo|Persona|privada|capacidad|kg/i.test(t), t); assert.equal(copia().marcha.length, 1);
  assert.equal(marchaDeCopia(copia())[0]!.equipo, 'Extrusora');
});
test('identidad sin señal: la misma cuenta, con sesión en el equipo y antes de que venza', () => {
  const c = conTurno(null, 'cuenta-a', 't1', copia(), T0);
  assert.ok(puedeRecuperar(c, 'cuenta-a', T0).ok);
  const no = (r: ReturnType<typeof puedeRecuperar>) => (r.ok ? 'ok' : r.motivo);
  assert.equal(no(puedeRecuperar(c, null, T0)), 'sin_sesion'); assert.equal(no(puedeRecuperar(c, 'cuenta-b', T0)), 'otra_cuenta'); assert.equal(no(puedeRecuperar(c, 'cuenta-a', T0 + 4 * 3_600_000)), 'vencido'); assert.equal(no(puedeRecuperar(null, 'cuenta-a', T0)), 'sin_copia');
});
test('copia: dos líneas a la vez; otra cuenta empieza de cero y lo vencido se va', () => {
  const c = conTurno(conTurno(null, 'a', 't1', copia(), T0), 'a', 't2', copia(iso(5), 't2'), T0); assert.deepEqual(c.turnos.map((t) => t.turno_id), ['t1', 't2']);
  assert.deepEqual(conTurno(c, 'b', 't3', copia(iso(3), 't3'), T0).turnos.map((t) => t.turno_id), ['t3']); assert.deepEqual(conTurno(c, 'a', 't2', null, T0 + 4 * 3_600_000).turnos, []);
  const a = { v: '', getItem: () => a.v, setItem: (_: string, x: string) => { a.v = x; } }; a.v = 'roto'; assert.equal(leerCopia(a), null); a.setItem(CLAVE_COPIA, JSON.stringify(c)); assert.equal(leerCopia(a)!.turnos.length, 2);
});
test('sesión del equipo: entera, en partes o ausente', () => {
  const s = sesion('cuenta-a'); assert.equal(cuentaDeLaSesion(`otra=1; sb-abc-auth-token=${s}`), 'cuenta-a');
  assert.equal(cuentaDeLaSesion(`sb-abc-auth-token.1=${s.slice(40)}; sb-abc-auth-token.0=${s.slice(0, 40)}`), 'cuenta-a');
  assert.equal(cuentaDeLaSesion(''), null); assert.equal(cuentaDeLaSesion('sb-abc-auth-token=basura'), null); assert.equal(cuentaDeLaSesion('sb-abc-auth-token-code-verifier=x'), null);
});
test('cola: cada registro lleva su equipo y si fue recuperado; lo retenido por el corte se avisa', async () => {
  const x = { turnoId: 't', titulo: 'Parada', detalle: '', creado: iso(0), dispositivo: 'eq', recuperado: true, usuario: 'a', evento: { uid: 'u', tipo: 'op_marcha' } } satisfies ItemCola;
  const e = eventoParaEnviar(x); assert.equal(e.dispositivo, 'eq'); assert.equal(e.recuperado, true); assert.equal(eventoParaEnviar({ ...x, recuperado: undefined }).recuperado, undefined);
  let cola: ItemCola[] = [x]; const notas: (string | undefined)[] = [];
  await vaciarCola({ leer: () => cola, quitar: (_, n) => { cola = []; notas.push(n); }, anotarError: () => {}, enviarUno: async () => ({ ok: true, retenido: true }), enLinea: () => true });
  assert.match(notas[0]!, /regularización/);
  let c = agregarConfirmado([], x, iso(1)); c = agregarConfirmado(c, x, iso(2)); assert.equal(c.length, 1); assert.ok(!('evento' in c[0]!));
});
test('conteo ciego: el silo de la soya no deja ver saldos ni faltantes', () => {
  const v = { aplica: true, aviso: { silo: 'A', queda_kg: 5, horas: 1, necesita_kg: 9, propuesta: [], sin_cubrir_kg: 0 }, silos: [{ id: 's', codigo: 'A', producto: 'Soya', estado: 'agotado', disponible_kg: 77, saldo_kg: 77, retenido_kg: 7, posterior_kg: 0, tope_kg: null, vence: null, actualizado_en: null, lotes: [{ lote: 'L', kg: 77, recibido: '', calidad: '' }] }],
    reparto: { total_kg: 100, asignado_kg: 90, falta_kg: 10, sin_silo_kg: 0, dudas: ['faltan 10 kg'], tramos: [{ orden: 1, fila: null, silo: 'A', producto: null, desde: '', hasta: '', parte_pct: 100, kg: 100, asignado_kg: 90, falta_kg: 10, lotes: [{ lote: 'L', antes_kg: 77, kg: 77, despues_kg: 0 }] }] } } as OrigenSoya;
  const r = sinSaldos(v), t = JSON.stringify([r.silos, r.reparto!.tramos, r.reparto!.dudas, r.aviso]); assert.ok(!/77|"falta_kg":10|agotado|faltan/.test(t), t); assert.equal(r.oculto, true);
});
