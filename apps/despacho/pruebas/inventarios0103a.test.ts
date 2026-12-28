/** Las 14 pruebas de aceptación de 01.03-A y el ensayo del corte. Todas las cantidades son inventadas o vienen del documento de reglas: ninguna sale del ERP. */
import assert from 'node:assert/strict';
import test from 'node:test';
import type { DatosAlmacen, LoteStock } from '../src/lib/panel/almacen.ts';
import { ubicaciones } from '../src/lib/panel/almacen.ts';
import type { CierrePendiente } from '../src/lib/panel/cierres.ts';
import { alCorte, brutos, diferencia, discrepan, practicaNueva, PREVIOS, abrirConteo, anotar, marcar } from '../src/lib/panel/conteoFisico.ts';
import { cursoDeMarcha } from '../src/lib/panel/enCurso.ts';
import { asuntosInv, indicadoresInv, leerDetalle, resumenInv, seccionesInv } from '../src/lib/panel/inventarios.ts';
import type { DatosInventario } from '../src/lib/panel/inventario.ts';
import { autonomia, brechas, cobertura, desfase, diferenciaDe, enCorte, espacio, evidencia, minutosMarcha, pendienteDe, pendientesDe, porciones, proyectado, rangoLibre, textoAutonomia, vigente } from '../src/lib/panel/reglasInv.ts';
import { CORTE_PREVISTO, porValidar, ventasDe, vistaInv } from '../src/lib/panel/resumenInv.ts';
import { almacenFicticio } from './apoyo/almacenFicticio.ts';

const HOY = '2027-03-10', x = almacenFicticio(HOY), d = x.panel(), v = resumenInv(d)!, NADA = { curso: null, sinBase: null }, H = 3_600_000, cerca = (a: number, b: number) => assert.ok(Math.abs(a - b) < 1e-6, `${a} no es ${b}`), sum = (xs: number[]) => xs.reduce((s, y) => s + y, 0);
let k = 0; const lote = (clase: string, kg: number, y: Partial<LoteStock> = {}): LoteStock => ({ ...x.almacen.lotes![0]!, id: `inv-${++k}`, codigo: `INV-${k}`, clase, kg, presentacion: 'granel', estado: 'liberado', silo_id: null, nave: null, vence: null, unidades: null, ...y });
const con = (lotes: LoteStock[], y: Partial<DatosAlmacen> = {}, inv: Partial<DatosInventario> = {}) => ({ ...d, almacen: { ...x.almacen, lotes, ...y }, inventario: { ...x.inventario, ...inv } as DatosInventario });

test('A1 · el total suma las categorías y lo retenido ya está adentro', () => {
  const y = vistaInv(con([lote('materia_prima', 600000), lote('aditivo', 180000), lote('aditivo', 20000, { estado: 'retenido' }), lote('subproducto', 15000), lote('terminado', 64000), lote('terminado', 11000, { estado: 'en_produccion' }), lote('terminado', 100000, { presentacion: 'saco_50', unidades: 2000 })]), null, NADA)!;
  assert.equal(y.total, 990000); assert.equal(y.calidad.total, 31000); assert.deepEqual(y.grupos.map((g) => g.kg), [600000, 200000, 15000, 175000]); assert.deepEqual([y.terminado.granel, y.terminado.envasado, y.conciliacion.categorias, y.conciliacion.ubicaciones], [75000, 100000, 0, 0]); cerca(sum(y.grupos.map((g) => g.pct!)), 100);
  assert.deepEqual([y.terminado.total, y.terminado.liberado, y.terminado.pendiente], [175000, 164000, 11000]); assert.equal(sum(y.posiciones.map((p) => p.kg)), y.total, 'tarjeta, composición y ubicaciones parten del mismo universo');
});
const QUIEN = { responsable: 'Persona de ejemplo', metodo: 'Altura medida' };
test('A2 · quince posiciones con saldo, tres vacíos recargados y dos en cero: 0 de 15', () => {
  const c = cobertura([...Array.from({ length: 15 }, () => ({ kg: 1000, cubierto: 0, verificada: false })), { kg: 0, cubierto: 0, verificada: false }, { kg: 0, cubierto: 0, verificada: false }]);
  assert.deepEqual([c.verificadas, c.universo, c.pctUbicaciones, c.pctKg, c.pendientes, c.vacias], [0, 15, 0, 0, 15, 2]);
  const vacio = evidencia({ en: '2027-03-05T12:00:00Z', kg: 0, tipo: 'cierre', libros: 0 }, [{ lugar: 'a', en: '2027-03-06T12:00:00Z', kg: 500 }], '2027-03-10T12:00:00Z'); assert.deepEqual([vacio.estado, vacio.valida], ['declarado', false]);
  const recargado = evidencia({ en: '2027-03-05T12:00:00Z', kg: 0, tipo: 'conteo', libros: 0, ...QUIEN }, [{ lugar: 'a', en: '2027-03-06T12:00:00Z', kg: 500 }], '2027-03-10T12:00:00Z'); assert.deepEqual([recargado.estado, recargado.valida, recargado.reconciliado], ['reconciliado', false, 500]);
  assert.equal(evidencia({ en: '2027-03-05T12:00:00Z', kg: 0, tipo: 'conteo', libros: 0, ...QUIEN }, [], '2027-03-10T12:00:00Z').valida, true, 'un cero medido sí vale');
  assert.equal(evidencia({ en: '2027-03-05T12:00:00Z', kg: 5, tipo: 'conteo', libros: 5, ...QUIEN }, null, '2027-03-10T12:00:00Z').estado, 'sin-dato', 'sin leer los movimientos no se da por vigente');
  const sinMedir = vistaInv(con(x.almacen.lotes!, {}, { confiabilidad: { ...x.inventario.confiabilidad!, silos: [] } }), null, NADA)!; assert.equal(sinMedir.cobertura.pctKg, 0); assert.ok(sinMedir.grupos.every((g) => g.fisico === null && g.diferencia === null), 'sin conteo no hay físico ni diferencia');
  assert.equal(sinMedir.cobertura.pendientes, Number(asuntosInv(con(x.almacen.lotes!, {}, { confiabilidad: { ...x.inventario.confiabilidad!, silos: [] } }), String).find((q) => q.id === 'contar')!.dato.match(/^\d+/)![0]), 'la alerta cuenta lo mismo que la tarjeta');
});
test('A3 · la diferencia compara lo contado con sus libros; sin libros no hay porcentaje', () => {
  assert.deepEqual(diferenciaDe(980, 1000), { kg: -20, pct: -2 }); assert.deepEqual(diferenciaDe(15, 0), { kg: 15, pct: null }); assert.equal(diferenciaDe(null, 1000), null); assert.deepEqual(diferenciaDe(-5, -10), { kg: 5, pct: 50 });
  const g = v.grupos.find((y) => y.grupo === 'terminado')!; assert.deepEqual([g.fisico, g.base, g.diferencia!.kg], [11880, 12000, -120], 'solo el silo contado: no se extrapola a los demás'); assert.equal(g.diferencia!.pct, -1);
});
const maquinas = [{ horas: 4, nominal: 1000 }, { horas: 4, nominal: 1000 }];
test('A4 · producción pendiente, saldo proyectado, margen y tiempo teórico', () => {
  const p = pendienteDe(maquinas, 0.85, 0), r = proyectado({ contable: 75000, capacidad: 4 * 21500, entradas: p.pendiente, salidas: 0 });
  assert.deepEqual([p.pendiente, r.saldo, r.margen], [6800, 81800, 4200]); assert.deepEqual(autonomia(r.margen, 1700, 0), { tipo: 'minutos', minutos: 148 }); assert.equal(textoAutonomia(autonomia(r.margen, 1700, 0)), '2 h 28 min');
  assert.deepEqual([autonomia(0, 1700, 0).tipo, autonomia(4200, null, 0).tipo, autonomia(4200, 1700, 1700).tipo], ['sin-margen', 'sin-base', 'sin-llenado']); assert.deepEqual(espacio(22000, 20000), { libre: 0, exceso: 2000, pct: 110.00000000000001 });
});
test('A5 · lo ya anotado no se suma otra vez y lo envasado sin descontar se resta', () => {
  const p = pendienteDe(maquinas, 0.85, 800), r = proyectado({ contable: 75000, capacidad: 86000, entradas: p.pendiente, salidas: 500 }); assert.deepEqual([p.pendiente, r.saldo, r.margen], [6000, 80500, 5500]);
  assert.deepEqual(pendienteDe(maquinas, 0.85, 7000), { estimado: 6800, pendiente: 0, sobra: 200 }, 'si anotó más de lo que dan sus horas, se avisa y no se resta');
});
test('A6 · lo libre es un rango mientras falte confirmar la clase', () => {
  assert.deepEqual(rangoLibre({ sacos: 100000, reservado: 5000, asignado: 85000, condicionado: 10000 }), { min: 0, max: 10000 }); assert.deepEqual(rangoLibre({ sacos: 100, reservado: 80, asignado: 50, condicionado: 0 }), { min: 0, max: 0 }, 'nunca negativo');
  const clases = new Map([['p', 'p'], ['p-a', 'p'], ['h', 'h']]); assert.deepEqual([porValidar({ producto_id: 'p', presentacion: null }, clases), porValidar({ producto_id: 'h', presentacion: 'saco_50' }, clases), porValidar({ producto_id: 'p-a', presentacion: 'saco_50' }, clases)], [['la clase', 'la presentación'], [], []]);
  const sinPresentacion = ventasDe({ ...d, inventario: { ...x.inventario, compromisos: x.compromisos.map((c, i) => (i ? c : { ...c, presentacion: null })) } as DatosInventario })!; assert.deepEqual([v.ventas!.total.libre.min, v.ventas!.total.libre.max], [5000, 5000]); assert.deepEqual([sinPresentacion.total.condicionado, sinPresentacion.total.libre.min, sinPresentacion.total.libre.max], [10000, 5000, 15000]);
});
test('A7 · lo que falta con lo liberado y si se libera lo pendiente, con y sin compatibilidad', () => {
  const q = { demanda: 500000, sacos: 100000, granel: 64000, pendiente: 11000 }; assert.deepEqual(brechas(q), { conLiberado: 336000, condicionado: 325000 }); assert.deepEqual(brechas({ ...q, incompatible: 10000 }), { conLiberado: 346000, condicionado: 335000 }); assert.deepEqual(brechas({ ...q, demanda: 100 }), { conLiberado: 0, condicionado: 0 });
  const w = v.ventas!; assert.deepEqual([w.demanda, w.brecha.conLiberado, w.brecha.condicionado], [72000, 20000, 8000]); assert.equal(w.demanda, sum(w.pedidos.map((p) => p.reserva + p.asignado + p.envasar + p.espera + p.producir)), 'cada kilo pedido está en un solo lugar');
  assert.deepEqual(w.horizontes.map((h) => [h.dias, h.ventas, h.demanda]), [[7, 1, 14000], [15, 2, 20000], [30, 3, 72000]], 'acumulados'); assert.deepEqual([w.conLiberado.ventas, w.condicionado.ventas, w.conLiberado.vencidas], [1, 1, 0]);
});
test('A8 · un cierre del día aprueba sus turnos: dos turnos y un cierre son dos documentos', () => {
  const y = (que: 'dia' | 'turno', linea_id: string, situacion: CierrePendiente['situacion']): CierrePendiente => ({ que, linea_id, linea: linea_id, fecha: HOY, turno: que === 'turno' ? 'Tarde' : null, situacion, limite: null, desde: null });
  const p = pendientesDe([y('turno', 'harina', 'por-aprobar'), y('turno', 'leche', 'por-aprobar'), y('dia', 'leche', 'por-aprobar'), y('turno', 'harina', 'en-plazo')]); assert.deepEqual([p.turnos, p.cierres, p.acciones, p.abiertos, p.conCierre], [2, 1, 2, 1, 1]); assert.deepEqual([p.vencidos, p.sinCierre], [0, 0], 'esperar aprobación no es estar vencido');
});
test('A9 · un lote retenido y vencido cuenta una vez; su reserva queda en riesgo', () => {
  const p = porciones({ estado: 'retenido', kg: 800, vence: '2027-03-01' }, { hoy: HOY, conAnalisis: true, retenido: 0 }); assert.deepEqual(p, [{ estado: 'multiple', kg: 800, motivos: ['vencido', 'retenido'] }]);
  assert.deepEqual(porciones({ estado: 'liberado', kg: 1000, vence: null }, { hoy: HOY, conAnalisis: true, retenido: 300 }).map((q) => [q.estado, q.kg]), [['retenido', 300], ['liberado', 700]], 'una retención parcial separa solo su parte');
  const l = lote('terminado', 800, { estado: 'retenido', vence: '2027-03-01', presentacion: 'saco_50', unidades: 16, nave: 'Nave 1' }), ex = [{ ...x.existencias[0]!, lote_id: l.id, codigo: l.codigo, presentacion: 'saco_50', impedimento: 'Retenido', fisico_kg: 800, retenido_kg: 800, reservado_kg: 0, disponible_kg: 0, en_carga_kg: 0, sin_respaldo_kg: 100 }], y = vistaInv(con([l], {}, { existencias: ex as never, compromisos: [] }), null, NADA)!;
  assert.deepEqual([y.calidad.total, y.calidad.lotes.length, y.ventas!.total.restringido, y.ventas!.total.enRiesgo, y.ventas!.total.libre.max], [800, 1, 800, 100, 0]); assert.ok(asuntosInv(con([l], {}, { existencias: ex as never, compromisos: [] }), String).some((q) => q.id === 'reserva-riesgo' && q.nivel === 1));
});
test('A10 · lo que se anuló con su mismo registro se ve, pero no es producto que haya entrado', () => {
  assert.equal(vigente({ lote_id: 'a', en: '', kg: 3000, anulada: { en: '', kg: 3000 } }), 0); assert.equal(vigente({ lote_id: 'a', en: '', kg: 3000, anulada: { en: '', kg: 1000 } }), 2000);
  assert.deepEqual(v.calidad.adiciones!.map((a) => [a.lote, a.kg, a.vigente]), [['EJ-G1', 3000, 0], ['EJ-G2', 1200, 1200]]); const a = asuntosInv(d, String).find((q) => q.id === 'adiciones')!; assert.match(a.dato, /EJ-G2/); assert.doesNotMatch(a.dato, /EJ-G1/);
  const de = (que: string) => v.respaldo.find((r) => r.que === que)!; assert.deepEqual([de('Con algún análisis').conformes, de('Con análisis posterior a la última entrada').conformes, de('Con dictamen aplicable').conformes], [3, 2, null], 'haber tenido un análisis no acredita el producto de hoy');
});
const t = (h: string) => `2027-03-10T${h}:00-04:00`;
test('A11 · dos paradas que se pisan se restan una vez: 40 minutos; sin marcha no hay estimación', () => {
  assert.equal(minutosMarcha([{ equipo: 'e1', desde: t('12:00'), hasta: t('13:00') }], [{ equipo: 'e1', desde: t('12:10'), hasta: t('12:25') }, { equipo: 'e1', desde: t('12:20'), hasta: t('12:30') }], t('14:00')).get('e1'), 40);
  const relevo = minutosMarcha([{ equipo: 'e1', desde: t('12:00'), hasta: t('13:00') }, { equipo: 'e1', desde: t('12:30'), hasta: null }, { equipo: 'e2', desde: t('12:00'), hasta: null }], [{ equipo: 'e2', desde: t('12:30'), hasta: null }], t('14:00')); assert.deepEqual([relevo.get('e1'), relevo.get('e2')], [120, 30], 'el relevo no duplica y la parada de una máquina no resta a la otra');
  const s = cursoDeMarcha({ ...d.planta!, tramos: new Map() }, x.c.ids.H, { ritmo: 1200, nominal: 1500 }); assert.equal(s.curso, null); assert.ok(s.sinBase!.motivo);
  const y = vistaInv(d, null, s)!; assert.equal(y.silos!.curso, null); assert.equal(y.silos!.libre, v.silos!.libre, 'el espacio en libros no cambia por un turno sin horas');
});
test('A12 · un hecho anterior al corte que llega después es una excepción que no se ajusta dos veces', () => {
  const c = t('15:00'); assert.deepEqual([enCorte(t('14:59'), t('15:05'), c), enCorte(c, c, c), enCorte(t('15:01'), t('15:01'), c), enCorte(t('14:00'), t('14:01'), c)], ['excepcion', 'dentro', 'despues', 'dentro']);
  assert.equal(enCorte('2027-03-10T23:50:00-04:00', '2027-03-11T00:10:00-04:00', '2027-03-11T00:00:00-04:00'), 'excepcion', 'cruza el día'); assert.equal(enCorte('2027-03-10T19:00:00Z', '2027-03-10T19:00:00+00:00', c), 'dentro', 'la misma hora escrita en otra zona');
  const r = alCorte({ en: c, kg: 1000 }, c, [{ id: 'a', en: t('14:59'), registrado: t('15:05'), kg: 200 }]); assert.deepEqual([r.kg, r.tardios.length], [1000, 1], 'se señala y no se suma: puede estar ya en lo contado');
});
test('A13 · nada se duplica y una fuente que falla queda sin dato', () => {
  const l = lote('terminado', 1000, { silo_id: x.S.t1 }), y = vistaInv(con([l]), null, NADA)!; assert.equal(y.total, 1000);
  const otro = vistaInv(con([{ ...l, silo_id: x.S.t2 }]), null, NADA)!; assert.equal(otro.total, 1000, 'un traslado interno cambia la ubicación, no el total'); assert.equal(sum(ubicaciones({ ...x.almacen, lotes: [{ ...l, silo_id: x.S.t2 }] }, x.inventario).map((u) => u.kg)), 1000);
  const dos = vistaInv(con([l], { calidad: { ...x.almacen.calidad!, analisis: new Map([[l.id, { n: 2, ultimo: x.ahora, fuera: 0 }]]) } }), null, NADA)!; assert.equal(sum(dos.calidad.matriz.map((m) => sum(Object.values(m.porEstado)))), 1000, 'dos análisis no son dos veces el lote');
  const f = resumenInv({ ...d, inventario: { ...x.inventario, existencias: null, compromisos: null, confiabilidad: null } as DatosInventario, almacen: { ...x.almacen, calidad: null, movimientos: null, medidas: null }, planta: { ...d.planta!, turnos: null } })!;
  assert.deepEqual([f.ventas, f.pasos, f.negativos, f.calidad.adiciones], [null, null, null, null]); assert.ok(['Existencias comerciales', 'Pedidos', 'Calidad', 'Turnos y cierres', 'Movimientos de silos'].every((q) => f.pendientes.includes(q))); assert.equal(resumenInv({ ...d, almacen: { ...x.almacen, lotes: null } }), null); assert.equal(indicadoresInv({ ...d, almacen: { ...x.almacen, lotes: null } })[0]!.valor, null);
  assert.equal(desfase([t('12:00'), t('12:02'), null]), 120);
});
test('A14 · dos saldos de 0,4 kg suman 0,8 antes de redondear', () => {
  const y = vistaInv(con([lote('terminado', 0.4, { silo_id: x.S.t1 }), lote('terminado', 0.4, { silo_id: x.S.t2 })]), null, NADA)!; cerca(y.total, 0.8); assert.deepEqual(y.posiciones.filter((p) => p.kg > 0).length, 2); cerca(y.cobertura.kg, 0.8);
  assert.match(indicadoresInv(con([lote('terminado', 0.4), lote('terminado', 0.4)]))[0]!.nota!, /0,8 kg/);
});

// ───────── Ensayo del corte del 28/12/2026 15:00, en memoria y con datos inventados ─────────
test('Ensayo del corte · registros anteriores, posteriores y tardíos, turno abierto y doble conteo', () => {
  const C = CORTE_PREVISTO, h = (n: number) => new Date(Date.parse(C) + n * H).toISOString(); assert.equal(new Date(C).toISOString(), '2026-12-28T19:00:00.000Z', 'las 15:00 son de Bolivia');
  const movs = [{ id: '1', en: h(-2), registrado: h(-2), kg: 5000 }, { id: '2', en: h(-0.2), registrado: h(0.5), kg: 700 }, { id: '3', en: h(0.3), registrado: h(0.3), kg: -1200 }, { id: '3', en: h(0.3), registrado: h(0.3), kg: -1200 }];
  assert.deepEqual(movs.map((m) => enCorte(m.en, m.registrado, C)), ['dentro', 'excepcion', 'despues', 'despues']);
  // Se midió 45 minutos después del corte: lo que salió en ese rato se devuelve, una sola vez.
  const medido = alCorte({ en: h(0.75), kg: 18800 }, C, movs); assert.deepEqual([medido.kg, medido.tardios.length], [20000, 1]);
  const dif = diferencia(medido.kg, 19300); assert.deepEqual([dif.clase, dif.kg], ['sobrante', 700], 'la diferencia es justo la recepción tardía: se explica con su documento, no se ajusta'); assert.deepEqual(brutos([dif, diferencia(900, 1000)]), { sobrante: 700, faltante: 100, pendientes: 0 });
  const listo = abrirConteo(PREVIOS.reduce((p, _, i) => marcar(p, i, true), practicaNueva())), dos = anotar(anotar(listo, { equipo: 'Equipo A', sacos: 390 }), { equipo: 'Equipo B', sacos: 391 }); assert.equal(discrepan(dos), true, 'dos equipos que no coinciden: se vuelve a contar'); assert.ok(anotar(anotar(listo, { equipo: 'Equipo A', sacos: 390 }), { equipo: 'Equipo A', sacos: 390 }).aviso, 'el mismo equipo no hace las dos cuentas');
  const antes = resumenInv({ ...d, leido: h(-3) })!; assert.equal(antes.previsto, C); assert.equal(v.previsto, null, 'pasada la fecha ya no se anuncia'); assert.equal(antes.checklist.find((q) => /Teléfonos/.test(q.que))!.estado, 'sin-comprobar', 'el ERP no sabe qué equipo tiene registros sin enviar'); assert.equal(antes.checklist.find((q) => q.que === 'Turnos abiertos')!.estado, 'pendiente');
  assert.equal(new Set(antes.checklist.map((q) => q.que)).size, antes.checklist.length); assert.ok(antes.checklist.every((q) => q.quien && q.hoy));
});
test('Conteo a ciegas · no hay instantánea, tarjetas, asuntos ni tablas con saldos', () => {
  for (const inv of [x.ciego, { ...x.inventario, silos: null } as DatosInventario]) { const c = { ...d, inventario: inv }; assert.equal(resumenInv(c), null); assert.deepEqual(asuntosInv(c, String), []); assert.doesNotMatch(JSON.stringify(seccionesInv('resumen', c)), /\d kg|EJ-|PED-/); }
  assert.equal(leerDetalle('silos'), 'silos'); assert.equal(leerDetalle('../x'), 'resumen'); assert.doesNotMatch(JSON.stringify(v), /NaN|undefined/);
});
