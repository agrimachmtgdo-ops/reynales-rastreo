import test from 'node:test';
import assert from 'node:assert/strict';
import { dictamenHis, sinDictamen, type LoteHis } from '../src/lib/dictamenHis.ts';
import { avisoHoras, cambia, lineasImpacto, resumenImpacto, textoMaximo, type FotoImpacto, type HorasMaximas, type PreviaLista } from '../src/lib/previaCorreccion.ts';
import { pendientesHisExt, silosProvisionales, situacionTurno, textoSituaciones, type TurnoPorDeclarar } from '../src/lib/hisExtPendientes.ts';
import { conflictosHis, rastroDeclaracion, silosDelTurno, type ConciliacionHisExt } from '../src/lib/conciliacionHis.ts';
import { cierresPendientes, contarCierres, porDeclararDe, textoCierres } from '../src/lib/panel/cierres.ts';
import { cuentaHisExt, estadoHisExt, textoExcepcionHis, type ExcepcionHis } from '../src/lib/hisExt.ts';
import { observaciones, type RevisionHise } from '../src/lib/revisionHise.ts';

// Todo inventado: turnos, silos, lotes y cantidades.
const lote = (x: Partial<LoteHis>): LoteHis => ({ lote: 'H-A', silo: 'H-1', estado: 'liberado', dictamen: 'automatica', ...x });
const horas = (x: Partial<HorasMaximas>): HorasMaximas => ({ equipo_id: 'a', nombre: 'Extrusora A', con_reloj: false, tramo_h: 8, paradas_min: 90, sin_hora_min: 0, maximo_h: 6.5, incompletas: 0, definitivo: true, horas: 6.5, exceso_h: 0, exceso_kg: 0, sin_explicar_h: 0, ...x });
const declarar = (x: Partial<TurnoPorDeclarar>): TurnoPorDeclarar => ({ turno_id: 'a', fecha: '2027-01-12', linea: 'Harina', turno: 'Mañana', estado: 'cerrado', responsable: 'Jefe ficticio', cerrado_en: null, pendiente_kg: 4900, silo_his: 'H-1', silo_soya: 'S-4', ...x });

const exc = (x: Partial<ExcepcionHis>): ExcepcionHis => ({ id: 'x', responsable: 'Persona ficticia', causa: 'Sin balanza', plazo: '2027-01-14T16:00:00Z', por: null, en: '2027-01-12T16:00:00Z', estado: 'autorizada', vigente: true, vencida: false, autoriza: 'Producción', autoriza_en: null, respuesta: null, ...x });

test('liberado por el sistema nunca se lee como dictamen de Calidad', () => {
  assert.match(dictamenHis(lote({})).texto, /por el sistema, sin dictamen/);
  assert.equal(dictamenHis(lote({ dictamen: 'calidad' })).clase, 'verde');
  assert.equal(dictamenHis(lote({ dictamen: 'calidad', posterior: true })).clase, 'oro');
  assert.equal(dictamenHis(lote({ dictamen: 'no_liberado', estado: 'retenido' })).texto, 'Retenido');
  assert.deepEqual(sinDictamen([lote({ lote: '1' }), lote({ lote: '2', dictamen: 'calidad' }), lote({ lote: '3', dictamen: 'calidad', posterior: true }), lote({ lote: '4', dictamen: 'recepcion' }), lote({ lote: '5', dictamen: 'persona' })]).map((l) => l.lote), ['1', '3', '5']);
  assert.equal(dictamenHis(lote({ dictamen: 'persona' })).texto, 'Liberado sin dictamen de Calidad');
});
test('horas posibles: la cuenta a la vista, exceso en rojo y lo no explicado en ámbar', () => {
  assert.equal(textoMaximo(horas({})), 'Hasta 6,5 h: 8 h menos 90 min de paradas');
  assert.equal(textoMaximo(horas({ paradas_min: 0, maximo_h: 8 })), 'Hasta 8 h: 8 h sin paradas');
  assert.equal(avisoHoras(horas({})), null);
  assert.equal(avisoHoras(horas({ horas: 7.5, exceso_h: 1, exceso_kg: 850 }))!.tono, 'rojo');
  assert.match(avisoHoras(horas({ horas: 5.5, sin_explicar_h: 1 }))!.texto, /1 h sin marcha ni parada/);
  assert.equal(avisoHoras(horas({ horas: null, sin_explicar_h: 6.5 })), null, 'sin horas anotadas no se acusa nada');
});

const foto = (x: Partial<FotoImpacto> = {}): FotoImpacto => ({ produccion_kg: 9350, materia_prima_kg: 9800, soya_kg: 9800, his_ext_kg: 0, pendiente_kg: 4900, faltante_kg: 0, consumos: [{ silo: 'S-4', clase: 'materia_prima', turno_kg: 4900, saldo_kg: 55100 }],
  harina: [{ lote: 'L-1', silo: 'E-1', estado: 'liberado', turno_kg: 9350, saldo_kg: 9350, silo_saldo_kg: 9350, capacidad_kg: 21700, envasado_kg: 0 }], envasados: [], despachos: [], ...x });
const previa = (antes: FotoImpacto, despues: FotoImpacto): PreviaLista => ({ estado: 'ok', antes, despues, horas: [], huella: 'x' });
test('vista previa: baja la harina, vuelve la soya y dice que lo envasado queda igual', () => {
  const env = [{ lote: 'L-2', estado: 'liberado', kg: 1000, saldo_kg: 1000 }];
  const p = previa(foto({ envasados: env }), foto({ envasados: env, produccion_kg: 8500, consumos: [{ silo: 'S-4', clase: 'materia_prima', turno_kg: 4000, saldo_kg: 56000 }] })), r = resumenImpacto(p);
  assert.equal(r[0], 'La harina del turno baja 850 kg.'); assert.equal(r[1], 'Vuelven 900 kg a S-4.'); assert.ok(r.includes('Lo envasado queda igual.')); assert.ok(r.includes('Nada de este turno se despachó.'));
  assert.deepEqual(lineasImpacto(p).filter(cambia).map((l) => l.concepto), ['Usado de S-4', 'Saldo de S-4', 'Producción del turno']);
});
test('vista previa: un silo que solo está en un lado figura en los dos, con el otro vacío', () => {
  const p = previa(foto(), foto({ consumos: [{ silo: 'S-3', clase: 'materia_prima', turno_kg: 4900, saldo_kg: 100 }] })), l = lineasImpacto(p);
  assert.equal(l.find((x) => x.concepto === 'Usado de S-4')!.despues, null); assert.equal(l.find((x) => x.concepto === 'Usado de S-3')!.antes, null);
});

test('abierto, por declarar y por aprobar no se mezclan', () => {
  const s = new Set(['b']);
  assert.deepEqual(['a', 'b', 'c', 'd'].map((id, i) => situacionTurno({ id, estado: ['abierto', 'cerrado', 'cerrado', 'aprobado'][i]! }, s)), ['abierto', 'por_declarar', 'por_aprobar', null]);
  assert.equal(textoSituaciones({ abierto: 1, por_declarar: 4, por_aprobar: 2 }), '1 abierto, 4 por declarar y 2 por aprobar');
  assert.equal(textoSituaciones({ abierto: 0, por_declarar: 0, por_aprobar: 0 }), 'Ninguno');
});
test('el panel cuenta aparte los cerrados que faltan declarar', () => {
  const lineas = [{ linea_id: 'l', linea: 'Harina', registro_consumo: 'turno' as const }], t = (id: string, estado: string) => ({ id, linea_id: 'l', fecha: '2027-01-12', turno: 'Mañana', estado });
  const xs = cierresPendientes(lineas as never, [t('a', 'cerrado'), t('b', 'cerrado')] as never, [], [], '2027-01-13T12:00:00Z', new Map(), new Set(['b']));
  assert.deepEqual([contarCierres(xs).porDeclarar, contarCierres(xs).porAprobar], [1, 1]); assert.equal(textoCierres(xs), '1 por declarar, 1 por aprobar');
  assert.equal(porDeclararDe({ inventario: null, pendientes: null } as never), null, 'si no se pudo leer, no se afirma nada');
});
test('con dos silos confirmados, los dos quedan provisionales y el turno abierto no vence', () => {
  assert.deepEqual([...silosProvisionales([declarar({ silo_soya: 'S-3, S-4' })])], ['H-1', 'S-3', 'S-4']);
  assert.equal(pendientesHisExt([declarar({ estado: 'abierto' })], '2027-01-20')[0]!.vencido, false);
  const [p] = pendientesHisExt([declarar({ excepcion: exc({}) })], '2027-01-13'); assert.deepEqual([p!.responsable, p!.vencido, p!.plazo], ['Persona ficticia', false, '2027-01-14']);
  const [q] = pendientesHisExt([declarar({ excepcion: exc({ estado: 'solicitada', vigente: false, autoriza: null }) })], '2027-01-13'); assert.deepEqual([q!.responsable, q!.vencido, q!.plazo], ['Jefe ficticio', true, '2027-01-12'], 'pedida y sin autorizar no da plazo');
});

const saldos = (s: string, his: number, soya: number) => ({ silo_his: 'H-1', his_kg: his, silo_soya: s, soya_kg: soya });
const regularizado = (x: object): ConciliacionHisExt['regularizados'][number] => ({ turno_id: 'a', fecha: '2027-01-12', turno: 'Mañana', por: null, en: '2027-01-12T16:00:00Z', silos_soya: 'S-4', datos: { metodo: 'pesado', kg: 3000, antes: saldos('S-1', 4900, 20000), despues: saldos('S-1', 1900, 20000) }, ...x });
test('conciliación: cada silo responde por lo suyo, sin compensarse entre ellos', () => {
  const t = { turno_id: 'a', fecha: '2027-01-12', turno: 'Mañana', responsable: null, cerrado_en: null, pendiente_kg: 4900, his_max_kg: 0, rechaza: null };
  const c: ConciliacionHisExt = { his: { silo: 'H-1', saldo_kg: 9000 }, soya: { silo: 'S-3, S-4', saldo_kg: 50100 }, conteo_his: null, turnos: [t], total_kg: 4900, his_max_kg: 4900, proyeccion: { his_min: 0, his_max: 0, soya_min: 0, soya_max: 0, suma: 0 }, regularizados: [],
    silos: [{ silo: 'S-3', saldo_kg: 100, falta_kg: 2450, min_kg: -2350, max_kg: 100 }, { silo: 'S-4', saldo_kg: 50000, falta_kg: 2450, min_kg: 47550, max_kg: 50000 }], sin_silo_kg: 500 };
  const r = conflictosHis(c); assert.ok(r.some((x) => /a S-3 le faltarían 2\.350 kg/.test(x))); assert.ok(!r.some((x) => /S-4/.test(x))); assert.ok(r.some((x) => /^500 kg no tienen silo de soya confirmado/.test(x)));
  assert.equal(silosDelTurno({ soya: [{ silo: 'S-3', kg: 2450 }, { silo: 'S-4', kg: 2450 }] }), 'S-3 (2.450 kg) y S-4 (2.450 kg)'); assert.equal(silosDelTurno({ soya: [{ silo: null, kg: 1 }] }), 'sin silo confirmado'); assert.equal(silosDelTurno({}), '');
});
test('trazabilidad: la constancia nueva dice silo y lote; la antigua con el silo fijo se señala y no se corrige', () => {
  assert.equal(rastroDeclaracion(regularizado({ datos: { metodo: 'pesado', kg: 3000, antes: saldos('S-4', 4900, 0), despues: saldos('S-4', 1900, 0), movidos: [{ silo: 'H-1', lote: 'H-A', kg: -3000, dictamen: 'automatica' }] } })).texto, 'H-1 H-A: −3.000 kg, sin dictamen de Calidad');
  const v = rastroDeclaracion(regularizado({})); assert.doesNotMatch(v.texto, /S-1/); assert.match(v.nota!, /anotó el saldo de S-1, pero la soya de ese turno sale de S-4/);
  assert.equal(rastroDeclaracion(regularizado({ silos_soya: 'S-1' })).nota, null);
});
test('con un conteo físico abierto no se muestra el saldo compartido', () => {
  const v = { aplica: true, saldo_kg: 4900, registrado_kg: 0, pendiente_kg: 4900 };
  assert.equal(cuentaHisExt({ ...v, fondo: [lote({ saldo_kg: 3000 }), lote({ saldo_kg: 1900 })] })[0]!.kg, 4900);
  assert.deepEqual(cuentaHisExt({ ...v, fondo: [lote({})] }), []);
});
test('excepción: solo la autorizada dice que puede entregar', () => {
  const f = () => 'EL DÍA';
  assert.match(textoExcepcionHis(exc({}), f).titulo, /^Puede entregar hasta/);
  for (const e of [exc({ estado: 'solicitada', vigente: false, autoriza: null }), exc({ estado: 'rechazada', vigente: false, respuesta: 'Ya hay balanza' }), exc({ estado: 'vencida', vigente: false, vencida: true })]) assert.doesNotMatch(textoExcepcionHis(e, f).titulo, /Puede entregar/);
  assert.match(textoExcepcionHis(exc({ estado: 'vencida', vigente: false, vencida: true, autoriza: null }), f).titulo, /^La solicitud venció/);
});
test('saldo cero: se pide la respuesta, no unos kilos, y no ensucia los saldos provisionales', () => {
  const entrega = { falta: true, sin_declarar: true, autoriza: false, tope_h: 12, obligatoria: true, excepcion: null }, v = { aplica: true, saldo_kg: 0, registrado_kg: 0, pendiente_kg: 0, entrega };
  assert.equal(estadoHisExt(v).tono, 'oro'); assert.match(estadoHisExt(v).texto, /^Falta decir si se usó/);
  assert.match(estadoHisExt({ ...v, incidencias: [{ id: 'i', nota: 'n', responsable: null, por: null, en: '', datos: { tipo: 'sin_saldo', declara: true, turno_estado: 'abierto' } }] }).texto, /incidencia: no se descontó/);
  const t = declarar({ pendiente_kg: 0, sin_declarar: true }); assert.match(pendientesHisExt([t])[0]!.detalle, /falta decir si se usó/); assert.equal(silosProvisionales([t]).size, 0);
  const r = { aplica: true, his_ext_por_registro: true, his_ext: { silo: 'H-1', ...v }, consumos: [], constancias: [], avances: [], silos: [], aprobado: false } as unknown as RevisionHise;
  assert.deepEqual(observaciones({ v: r, alertas: [], jefe: null, equipos: [] }).map((o) => [o.clave, o.estado]), [['his_ext', 'bloquea']]);
  const s = { ...r, his_ext: { ...r.his_ext, entrega: { ...entrega, obligatoria: false } } } as RevisionHise; assert.equal(observaciones({ v: s, alertas: [], jefe: null, equipos: [] })[0]!.estado, 'por_revisar', 'con el control apagado, avisa');
});
test('con una parada incompleta las horas posibles son provisionales y no se afirma un exceso', () => {
  const x = horas({ horas: 7.5, exceso_h: 1, exceso_kg: 850, incompletas: 1, definitivo: false });
  assert.match(textoMaximo(x), /^Provisional, hasta 6,5 h/); assert.equal(avisoHoras(x)!.tono, 'ambar'); assert.match(avisoHoras(x)!.texto, /una parada le falta/); assert.doesNotMatch(avisoHoras(x)!.texto, /de más/);
});
