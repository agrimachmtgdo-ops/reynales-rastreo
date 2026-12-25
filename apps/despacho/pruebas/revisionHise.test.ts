import test from 'node:test';
import assert from 'node:assert/strict';
import {
  avisoPrincipal, balanceHise, detalleMatematico, diferenciaFisica, existenciasHise, filasEquipos, metodoConsumo, motivosOeeProvisional, observaciones, participacion, resumenMovimientos, silosSobreCapacidad, textoDevolucion, textoMedicion,
  type ConsumoRevision, type RevisionHise,
} from '../src/lib/revisionHise.ts';
import type { EstimadoTurno } from '../src/lib/estimado.ts';

const consumo = (x: Partial<ConsumoRevision>): ConsumoRevision => ({ id: x.producto ?? 'c', clase: 'aditivo', kg: 100, silo: 'G-1', estimada: false, calculada: false, nota: null, registrado_en: '2027-01-02T12:00:00Z', registrado_por: 'Persona ficticia', producto: 'X', lotes: [], metodo: null, ...x });
const base = (x: Partial<RevisionHise> = {}): RevisionHise => ({
  aplica: true, his_ext_por_registro: true, his_ext: { aplica: true, silo: 'H-1', saldo_kg: 4900, registrado_kg: 0, pendiente_kg: 4900, puede: true }, rechaza: null, opera: true, avanza: true, aprobado: false, justifica: true,
  proceso: { inicial_kg: null, final_kg: null }, faltante_kg: 0, otros_pendientes: [],
  equipos: [{ id: 'a', nombre: 'Extrusora A', oficial: false, en_pruebas: true, lectura: false }, { id: 'b', nombre: 'Extrusora B', oficial: false, en_pruebas: false, lectura: false }],
  consumos: [consumo({ producto: 'Soya industrial', clase: 'materia_prima', kg: 3605.2, calculada: true }), consumo({ producto: 'Sésamo', kg: 150 }), consumo({ producto: 'Poroto mungo', kg: 250 }), consumo({ producto: 'Expeller', kg: 700 })],
  silos: [{ silo: 'E-1', capacidad_kg: 21700, antes_kg: 0, turno_kg: 9350, otros_turnos_kg: 0, envasado_kg: 0, ajustes_kg: 0, saldo_kg: 9350, turnos: [] }],
  lotes: [{ lote_id: 'l', codigo: 'L-1', estado: 'en_produccion', silo: 'E-1', turno_kg: 9350, saldo_kg: 9350, total_kg: 9350, turnos: 1, envasado_kg: 0, envasados: [] }],
  avances: [], constancias: [], ...x,
});
const est: EstimadoTurno = { aplica: true, factor: 0.85, total_kg: 9350, materia_prima_kg: 8505.2, rendimiento_teorico_kg_t: 970, extrusoras: [
  { id: 'a', nombre: 'Extrusora A', capacidad_kg_h: 1000, turno_h: 7.2, paradas_min: 0, marcha_h: 5.5, kg: 4675, fuente: 'manual', horas_efectivas: 5.5 },
  { id: 'b', nombre: 'Extrusora B', capacidad_kg_h: 1000, turno_h: 7.2, paradas_min: 0, marcha_h: 5.5, kg: 4675, fuente: 'horario' }] };
const bal = (v: RevisionHise, x = {}) => balanceHise({ v, estimado: est, produccionKg: 9350, mermaKg: 0, toleranciaPct: 1, ...x });
const completo = (his: number, soya: number) => base({ his_ext: { aplica: true, silo: 'H-1', pendiente_kg: 0, registrado_kg: his }, consumos: [consumo({ clase: 'materia_prima', kg: soya, calculada: true }), consumo({ clase: 'subproducto', kg: his, metodo: { metodo: 'pesado', unidades: null, peso_unidad_kg: null, fundamento: null, por: null, en: '' } }), consumo({ kg: 1100 })] });

test('1 · con HIS-EXT por declarar el balance es provisional y no hay rendimiento, diferencia ni participación', () => {
  const b = bal(base());
  assert.equal(b.estado, 'provisional');
  assert.deepEqual([b.entraKg, b.necesariaKg, b.rendimientoPct, b.diferenciaKg, b.diferenciaPct], [4705.2, 9605.2, null, null, null]);
  assert.equal(participacion(base(), 200), null);
  const math = detalleMatematico(b, est);
  assert.equal(math.at(-1)!.resultado, '198,7 %');
  assert.match(math.at(-1)!.concepto, /no es un rendimiento/);
});
test('2 a 4 · completo: la pérdida prevista no es diferencia y el balance no se presenta como eficiencia', () => {
  for (const v of [completo(0, 8505.2), completo(2700, 5805.2), completo(3180.5, 5324.7)]) {
    const b = bal(v);
    assert.equal(b.estado, 'calculado');
    assert.equal(b.diferenciaKg, 0);
    assert.equal(b.perdidaPrevistaKg, 255.2);
    assert.equal(b.rendimientoPct, 97.3);
  }
  assert.equal(participacion(completo(0, 8505.2), 1100), 11.5);
});
test('la merma registrada es parte de la pérdida prevista', () => {
  const b = bal(completo(0, 8505.2), { mermaKg: 120 });
  assert.deepEqual([b.mermaKg, b.perdidaPrevistaKg, b.diferenciaKg], [120, 135.2, 0]);
});
test('15 · con todo declarado y kilos de más hay desviación', () => {
  const b = bal(completo(11000, 0));
  assert.equal(b.estado, 'desviacion');
  assert.deepEqual([b.diferenciaKg, b.diferenciaPct, b.semaforo], [2420, 20, 'rojo']);
});
test('5 · cada método con su nombre; sin dato no se supone que se pesó', () => {
  assert.equal(metodoConsumo(consumo({})).texto, 'Sin indicar');
  assert.equal(metodoConsumo(consumo({ calculada: true })).texto, 'Cálculo por receta');
  const m = metodoConsumo(consumo({ metodo: { metodo: 'sacos', unidades: 4, peso_unidad_kg: 50, fundamento: null, por: null, en: '' } }));
  assert.deepEqual([m.texto, m.detalle], ['Conteo de sacos', '4 × 50 kg']);
  assert.equal(metodoConsumo(consumo({ metodo: { metodo: 'sin_respaldo', unidades: null, peso_unidad_kg: null, fundamento: 'Sin boleta', por: null, en: '' } })).estado.clase, 'rojo');
});
test('6 · sin horómetro no hay cero horas, y el OEE es provisional', () => {
  assert.equal(textoMedicion(base().equipos[1], {}), 'Horómetro no instalado');
  assert.match(textoMedicion(base().equipos[0], {}), /en pruebas que no se usa/);
  assert.equal(textoMedicion({ oficial: true, en_pruebas: false, lectura: false }, {}), 'Sin medición disponible');
  const q = filasEquipos(base(), est, { turno_h: 7, factor_carga: 0.7, kwh: 423.5, equipos_sin_potencia: 0, kwh_medidor: null, equipos: [{ id: 'a', nombre: 'A', potencia_kw: 110, marcha_h: 6, fuente: 'horario', kwh: 423.5 }] }, null, () => 4);
  assert.deepEqual([q[0]!.categoria, q[1]!.categoria, q[0]!.kwhT, q[1]!.kwh, q[0]!.energiaMedida], ['declarada', 'estimada', 90.6, null, false]);
  assert.equal(motivosOeeProvisional(base(), q, false).length, 3);
});
test('7 a 9 · estimada, comprobada, en silo, envasada, liberada y disponible por separado', () => {
  const v = base({ lotes: [{ lote_id: 'l', codigo: 'L-1', estado: 'liberado', silo: 'E-1', turno_kg: 9350, saldo_kg: 9000, total_kg: 18700, turnos: 2, envasado_kg: 11400, envasados: [
    { lote_id: 'x', codigo: 'S-1', estado: 'liberado', kg: 5000, saldo_kg: 5000, retenido_kg: 0, disponible_kg: 4000, impedimento: null }, { lote_id: 'y', codigo: 'S-2', estado: 'en_analisis', kg: 6400, saldo_kg: 6400, retenido_kg: 0, disponible_kg: 0, impedimento: 'En análisis' }] }] });
  const p = new Map(existenciasHise(v, 9350, [], false).map((x) => [x.clave, x]));
  assert.deepEqual(['estimada', 'comprobada', 'en_silo', 'envasada', 'liberada', 'retenida', 'disponible'].map((k) => p.get(k)!.kg), [9350, null, 9000, 11400, 5000, 6400, 4000]);
  assert.match(p.get('envasada')!.detalle, /no solo de este turno/);
  const c = existenciasHise(v, 9350, [{ silo_id: 's', silo: 'E-1', capacidad_kg: 21700, saldo_kg: 0, exceso_kg: null, ultimo_envasado: null, sin_comprobar: { desde: null, calculada_kg: 0, envasada_kg: 0 }, comprobado: { desde: null, hasta: '', control: 'conteo', fisico_kg: 0, calculada_kg: 18700, comprobada_kg: 18200, diferencia_kg: -500 } }], true);
  assert.equal(c[1]!.kg, 18200);
});
test('14 · el control físico se compara con lo calculado y no se ajusta el turno', () => {
  const silo = (comprobada: number) => [{ silo_id: 's', silo: 'E-1', capacidad_kg: 21700, saldo_kg: 0, exceso_kg: null, ultimo_envasado: null, sin_comprobar: { desde: null, calculada_kg: 0, envasada_kg: 0 }, comprobado: { desde: '', hasta: '', control: 'conteo' as const, fisico_kg: 0, calculada_kg: 9350, comprobada_kg: comprobada, diferencia_kg: comprobada - 9350 } }];
  const f = diferenciaFisica(base(), silo(9000))!;
  assert.deepEqual([f.kg, f.pct], [-350, -3.7]);
  const o = observaciones({ v: base(), alertas: [], jefe: null, equipos: [], fisica: f }).find((x) => x.clave === 'control_fisico')!;
  assert.match(o.observacion, /350 kg menos que lo calculado/);
  assert.equal(observaciones({ v: base(), alertas: [], jefe: null, equipos: [], fisica: diferenciaFisica(base(), silo(9340)) }).some((x) => x.clave === 'control_fisico'), false);
  assert.equal(diferenciaFisica(base(), []), null);
});
test('10 · silo sobre su capacidad: se aprueba con justificación escrita, que caduca si el exceso crece', () => {
  const v = base({ silos: [{ silo: 'E-1', capacidad_kg: 21700, antes_kg: 0, turno_kg: 9350, otros_turnos_kg: 18700, envasado_kg: 0, ajustes_kg: 0, saldo_kg: 28050, turnos: [] }] });
  assert.equal(silosSobreCapacidad(v).length, 1);
  const silo = (x: RevisionHise) => observaciones({ v: x, alertas: [{ clave: 'silo_sobre_capacidad', texto: 'x', nivel: 'rojo', bloquea: true }], jefe: 'Jefe ficticio', equipos: [] }).filter((o) => /silo/.test(o.clave));
  assert.deepEqual(silo(v).map((o) => [o.clave, o.estado]), [['silo:E-1', 'bloquea']]);
  assert.doesNotMatch(textoDevolucion(v, observaciones({ v, alertas: [], jefe: null, equipos: [] })), /E-1 figura/);
  const con = (saldo_kg: string) => ({ ...v, avances: [{ id: '2', clave: 'silo:E-1', estado: 'en_gestion' as const, responsable: null, nota: 'Se avisó', datos: null, por: 'P', en: '' }, { id: '1', clave: 'silo:E-1', estado: 'justificado' as const, responsable: null, nota: 'Contado: faltan 130 sacos por registrar', datos: { saldo_kg }, por: 'Persona ficticia', en: '' }] });
  assert.deepEqual(silo(con('28050')).map((o) => [o.estado, o.motivo, o.responsable]), [['resuelto', 'Contado: faltan 130 sacos por registrar', 'Persona ficticia']]);
  assert.equal(silo(con('25000'))[0]!.estado, 'bloquea');
  assert.equal(silo({ ...v, aprobado: true })[0]!.estado, 'por_revisar');
});
test('observaciones: qué, por qué, quién y cómo; lo que bloquea va primero y nada se resuelve con un avance', () => {
  const v = base({ avances: [{ id: '1', clave: 'his_ext', estado: 'sin_respaldo', responsable: 'Otra persona', nota: 'No hay planilla', datos: null, por: 'P', en: '' }] });
  const o = observaciones({ v, alertas: [{ clave: 'his_ext_por_declarar', texto: 'x', nivel: 'rojo', bloquea: true }], jefe: 'Jefe ficticio', equipos: [] });
  assert.equal(o[0]!.estado, 'bloquea');
  assert.match(o[0]!.observacion, /sin respaldo: hasta 4\.900 kg/);
  assert.equal(o[0]!.responsable, 'Otra persona');
  assert.equal(o.filter((x) => x.clave === 'his_ext').length, 1);
  assert.ok(o.some((x) => x.clave === 'metodo_consumos' && x.estado === 'por_revisar'));
});
test('11 · aviso según el permiso y texto para devolver con el dato exacto', () => {
  const obs = observaciones({ v: base(), alertas: [], jefe: 'Jefe ficticio', equipos: [] });
  assert.match(avisoPrincipal({ v: base(), obs, puedeDevolver: true, jefe: 'Jefe ficticio' }).accion, /^Declárelo/);
  assert.match(avisoPrincipal({ v: base({ rechaza: 'Pasaron más de 2 horas' }), obs, puedeDevolver: true, jefe: 'Jefe ficticio' }).accion, /^Devuelva el turno a Jefe ficticio/);
  assert.match(avisoPrincipal({ v: base({ opera: false }), obs, puedeDevolver: false, jefe: null }).accion, /cuando producción le devuelva/);
  const t = textoDevolucion(base(), obs);
  assert.match(t, /H-1, hasta 4\.900 kg/);
  assert.ok(t.length >= 10 && t.length <= 500);
  assert.equal(avisoPrincipal({ v: completo(0, 8505.2), obs: [], puedeDevolver: false, jefe: null }).tono, 'verde');
});
test('la vista previa se cuenta en una frase', () => {
  assert.equal(resumenMovimientos({ estado: 'ok', movimientos: [{ silo: 'H-1', lote: 'Q-1', producto: 'HIS-EXT', kg: -2700, saldo_kg: 2200 }] }), 'Salen 2.700 kg de HIS-EXT de H-1 (lote Q-1, quedan 2.200 kg).');
  assert.equal(resumenMovimientos({ estado: 'ok', movimientos: [] }), 'No mueve inventario.');
});
