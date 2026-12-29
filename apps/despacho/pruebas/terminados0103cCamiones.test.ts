/** Lo cargado que no salió (01.03-C, observación final): cargado no es despachado, sigue sujeto a comprobación, y ningún kilo se cuenta dos veces. Camiones, placas y cantidades inventados. */
import assert from 'node:assert/strict';
import test from 'node:test';
import type { LoteViajePT, ViajePT } from '../src/lib/panel/almacen.ts';
import { camionesPT, estadoEn, salidaDe, sinComprobar } from '../src/lib/panel/cargasPT.ts';
import { seccionesInv, tablasResumen, resumenInv, terminadosPT } from '../src/lib/panel/inventarios.ts';
import { NOMBRE_LINEA } from '../src/lib/panel/resumenInv.ts';
import { SIN_FILTRO_PT, camionDe, hojasPT, tablasPT } from '../src/lib/panel/tablasPT.ts';
import { suma } from '../src/lib/panel/modelo.ts';
import { mas } from './apoyo/panelFicticio.ts';
import { resumenFicticio } from './apoyo/resumenFicticio.ts';
import { conTerminados } from './apoyo/terminadosFicticio.ts';

const HOY = '2027-03-10', r = resumenFicticio(HOY), c = conTerminados(r, HOY), pt = c.almacen.terminados!, H = NOMBRE_LINEA.harina!, L = NOMBRE_LINEA.leche!, panel = (y: object = {}) => r.panel({ inventario: c.inventario as never, almacen: { ...c.almacen, terminados: { ...pt, ...y } } as never }), con = (y: object = {}) => terminadosPT(panel(y))!, t = con(), de = (n: string, x = t) => x.filas.find((f) => f.nombre === n)!, tabla = (q: string, x = t, id = '', f = SIN_FILTRO_PT) => tablasPT(x, 'pedidos', id, f).find((y) => y.id === q)!, h = (d: number, k = 15) => `${mas(HOY, -d)}T${k}:00:00Z`;
const lote = (id: string, y: Partial<LoteViajePT> = {}): [string, LoteViajePT] => [id, { id, estado: 'liberado', vence: null, analisis: h(4), entrada: h(5), certificado: false, cambios: [], ...y }];
const viaje = (id: string, y: Partial<ViajePT> = {}, lineas: Partial<ViajePT['lineas'][number]>[] = [{}]): ViajePT => { const ls = lineas.map((x) => ({ lote_id: 'a', lote: 'A', producto_id: 'p', presentacion: 'saco_50', kg: 100, unidades: 2, en: h(2), quien: 'Quien carga', ...x })), total = ls.reduce((s, x) => s + x.kg, 0); return { id, tipo: 'mision', codigo: `M-${id}`, enlace: null, placa: `P-${id}`, pedido: null, venta: null, etapa: 'programado', cerrada: true, salida: null, marco: null, autorizada: null, kgViaje: total, descontado: [total], exige: ['factura'], documentos: ['factura'], lineas: ls, ...y }; };
const mirar = (viajes: ViajePT[], lotes: [string, LoteViajePT][] = [lote('a')], y: object = {}) => camionesPT({ hoy: HOY, viajes, lotes: new Map(lotes), origenes: new Map(), retenido: () => 0, ...y });

test('salida: vale la de Portería o el viaje en ruta; estar cargado no es haber salido', () => {
  assert.deepEqual([salidaDe({ etapa: 'cargado' }), salidaDe({ etapa: 'programado', salida_porteria: null }), salidaDe({ etapa: 'cancelado' })], [null, null, null]);
  assert.deepEqual(salidaDe({ etapa: 'cargado', salida_porteria: h(1), enRuta: h(0) }), { en: h(1), por: 'porteria' }); assert.deepEqual([salidaDe({ etapa: 'en_ruta', enRuta: h(1) }), salidaDe({ etapa: 'entregado' })], [{ en: h(1), por: 'viaje' }, { en: null, por: 'viaje' }]);
  const l = { estado: 'liberado', cambios: [{ de: 'en_analisis', a: 'liberado', en: h(2) }, { de: 'liberado', a: 'retenido', en: h(1) }, { de: 'retenido', a: 'liberado', en: h(0) }] };
  assert.deepEqual([estadoEn(l, h(3)), estadoEn(l, h(2)), estadoEn(l, h(1, 20)), estadoEn(l, h(0, 20)), estadoEn({ estado: 'en_analisis', cambios: [] }, h(3)), estadoEn(l, null)], ['en_analisis', 'liberado', 'retenido', 'liberado', 'en_analisis', null]);
});
test('cargado sin salida: sigue sujeto a dictamen, análisis, retención, documentos y cierre', () => {
  const uno = (y: Partial<ViajePT>, l: Partial<LoteViajePT> = {}, z: object = {}) => mirar([viaje('1', { etapa: 'cargado', ...y })], [lote('a', l)], z).porSalir[0]!;
  assert.deepEqual([uno({}).faltan, uno({}).quien], [[], ['Portería']]);
  assert.deepEqual(uno({}, { estado: 'en_analisis', analisis: null }).faltan, ['dictamen de Calidad', 'análisis del lote']); assert.deepEqual(uno({}, { analisis: h(6) }).faltan, ['análisis posterior al último ingreso']);
  assert.deepEqual([uno({ documentos: [] }).faltan, uno({ documentos: [] }).quien], [['documentos de salida: factura'], ['Despacho', 'Portería']]); assert.deepEqual(uno({ exige: null }).faltan, ['saber qué documentos pide su salida']); assert.deepEqual(uno({ cerrada: false }).faltan, ['cierre de carga']);
  assert.deepEqual(uno({}, {}, { retenido: () => 40 }).faltan, ['resolver 40 kg que Calidad retiene']); assert.deepEqual(uno({}, { vence: mas(HOY, -1) }).faltan, ['producto vigente']);
  assert.deepEqual([uno({ exige: ['certificado_analisis'] }).faltan, uno({ exige: ['certificado_analisis'] }, { certificado: true }).faltan], [['certificado de análisis, que pide el pedido'], []]);
  assert.equal(mirar([viaje('1', { etapa: 'cargado' }, [{}, { kg: 50, unidades: 1 }])]).porSalir[0]!.kg, 150, 'dos tandas del mismo lote son una carga'); assert.equal(mirar([viaje('1', {}, [{ en: h(200) }])]).porSalir.length, 1, 'lo que sigue en planta se ve aunque sea viejo');
});
test('despachado sin liberar: compara la hora de la salida con la decisión de Calidad', () => {
  const s = { etapa: 'en_ruta', autorizada: true, salida: { en: h(1), por: 'porteria' as const } }, x = mirar([viaje('1', s, [{ lote_id: 'a' }, { lote_id: 'b', lote: 'B' }, { lote_id: 'c', lote: 'C' }]), viaje('2', { ...s, salida: { en: h(40), por: 'porteria' } })], [lote('a'), lote('b', { estado: 'en_analisis' }), lote('c', { cambios: [{ de: 'en_analisis', a: 'liberado', en: h(0) }] })]);
  assert.deepEqual(x.sinLiberar.map((q) => [q.lote, q.alSalir, q.despues]), [['B', 'en_analisis', null], ['C', 'en_analisis', h(0)]]); assert.equal(x.salio.get('p'), 300, 'lo de hace 40 días no entra'); assert.equal(x.porSalir.length, 0);
});
test('inconsistencias: van aparte, dicen el área y no se reclaman las de antes de que Portería marcara', () => {
  const p = (d: number) => ({ en: h(d), por: 'porteria' as const }), v = (d: number) => ({ en: h(d), por: 'viaje' as const }), que = (xs: ViajePT[], ls?: [string, LoteViajePT][]) => mirar([viaje('0', { etapa: 'en_ruta', autorizada: true, salida: p(10) }, [{ en: h(11) }]), ...xs], ls).cruces.map((q) => [q.viaje.id, q.que.join(' | '), q.quien.join(', ')]);
  assert.deepEqual(que([]), []); assert.deepEqual(que([viaje('1', { etapa: 'en_ruta', salida: v(12) }, [{ en: h(13) }])]), []);
  assert.deepEqual(que([viaje('1', { etapa: 'en_ruta', salida: v(1) })]), [['1', 'El viaje salió y Portería no anotó su salida', 'Portería']]);
  assert.deepEqual(que([viaje('1', { etapa: 'cargado' })])[0]![1], 'El viaje ya figura cargado: la lista del día de Portería muestra solo los programados'); assert.deepEqual(que([viaje('1', {})]), []);
  assert.match(que([viaje('1', { etapa: 'en_ruta', autorizada: false, salida: p(1) }, [{ en: h(0) }])])[0]![1]!, /sin autorización \| La carga se anotó después de la salida/);
  assert.match(que([viaje('1', { etapa: 'en_ruta', autorizada: true, salida: p(1) })], [lote('a', { estado: 'en_analisis' })])[0]![1]!, /^Portería la marcó autorizada y Calidad no había liberado el lote/);
  assert.match(que([viaje('1', { descontado: [90], kgViaje: 120 })])[0]![1]!, /se descontaron 90 kg \| El viaje dice 120 kg y sus lotes suman 100 kg/); assert.match(que([viaje('1', {}, [{ lote_id: null, lote: 'a mano' }])])[0]![1]!, /Hay carga sin su lote de inventario/); assert.match(que([viaje('1', { etapa: 'cancelado' })])[0]![1]!, /cancelado y su carga no se descargó/);
});
test('un camión con varios lotes: solo lo no liberado se marca, con lote, placa, misión y responsable', () => {
  const f = de(H).camion!; assert.deepEqual(f, { porSalir: 1500, porComprobar: 1500, sinLiberar: 2000, siguen: 2000, salio: 5000, soloViaje: 0, incierto: 0, sinLiberarIncierto: 0 }); assert.deepEqual(de(L).camion, { porSalir: 0, porComprobar: 0, sinLiberar: 3000, siguen: 0, salio: 3000, soloViaje: 3000, incierto: 0, sinLiberarIncierto: 0 });
  const x = tabla('cargas'); assert.deepEqual(x.filas.map((q) => [q[0]!.t, q[0]!.baja![0], q[2]!.t, q[3]!.kg, q[5]!.t]), [['EJ-002', 'MSN-EP-2', 'EP-HS', 1000, 'Liberado'], ['EJ-002', 'MSN-EP-2', 'EP-X1', 500, 'En análisis']]); assert.match(x.filas[1]!.at(-2)!.baja!.join(' '), /Dictamen de Calidad.*Documentos de salida: factura/); assert.deepEqual([x.filas[1]!.at(-1)!.t, x.filas[1]!.at(-1)!.baja], ['Calidad, Despacho, Portería', ['Registró la carga: Almacén de ejemplo']]);
  assert.deepEqual(tabla('sin-liberar').filas.map((q) => [q[0]!.t, q[2]!.t, q[3]!.kg, q[6]!.t]), [['EJ-004', 'EP-X3', 2000, 'En análisis'], ['EJ-003', 'EP-X2', 3000, 'Liberado después']]);
  assert.deepEqual(tabla('cruces').filas.map((q) => q[0]!.t).sort(), ['EJ-002', 'EJ-003', 'EJ-004']); assert.deepEqual(tabla('camiones').filas.map((q) => [q[0]!.t, ...q.slice(1).map((y) => y.kg)]), [[H, 1500, 1500, 5000, 0, 2000, 2000], [L, 0, 0, 3000, 0, 3000, 0]]);
  const a = t.asuntos.filter((q) => /^(camion|salio)-/.test(q.id)); assert.deepEqual(a.map((q) => [q.nivel, q.tono, q.producto, q.kg]), [[1, 'alerta', H, 2000], [1, 'alerta', H, 1500]]); assert.match(a[1]!.que, /EJ-002 antes de que salga/); assert.match(camionDe(f).baja!.join(' '), /Siguen sin liberar: 2\.000 kg/);
});
test('sin doble cuenta: los camiones no cambian libros, reservas, demanda, libre ni entregas', () => {
  const sin = con({ viajes: [], lotesViaje: new Map() }), foto = (x: typeof t) => x.filas.map((f) => [f.nombre, f.kg, f.sinLiberar, f.libre, f.falta, f.hoy, f.entregas.map((e) => [e.id, e.kg, e.reserva, e.listo, e.envasar, e.espera, e.producir, e.evidencia]), f.clases, f.plan]); assert.deepEqual(foto(t), foto(sin)); assert.deepEqual([t.total, t.reservas], [sin.total, sin.reservas]);
  const f = tabla('contratos').filas.find((q) => q[0]!.t === 'PED-EP-1')!.filter((q) => 'kg' in q).map((q) => q.kg); assert.deepEqual(f, [5500, 3000, 0, 1500, 1000]); assert.equal(f[1]! + f[2]! + f[3]! + f[4]!, f[0]);
  const a = tablasResumen(resumenInv(panel())!), b = tablasResumen(resumenInv(panel({ viajes: [], lotesViaje: new Map() }))!); assert.deepEqual(a, b, 'el Resumen y Compromisos tampoco cambian'); assert.deepEqual(seccionesInv('compromisos', panel()), seccionesInv('compromisos', panel({ viajes: [], lotesViaje: new Map() })));
});
test('sin poder leer los camiones queda «Sin dato», y el filtro de clase y el Excel los alcanzan', () => {
  const x = con({ viajes: null }); assert.deepEqual([x.camiones, de(H, x).camion], [null, null]); assert.ok(x.sinLeer.includes('Camiones y sus salidas')); for (const q of ['camiones', 'cargas', 'sin-liberar', 'cruces']) assert.match(tabla(q, x).vacio, /sin dato/, q); assert.equal(camionDe(null).t, 'Sin dato'); assert.equal(tabla('contratos', x).filas[0]!.some((q) => q.t === 'Sin dato'), true);
  assert.deepEqual(tabla('sin-liberar', t, de(L).id, { ...SIN_FILTRO_PT, clase: 'C-2:C-1' }).filas.length, 1); assert.deepEqual(tabla('sin-liberar', t, de(L).id, { ...SIN_FILTRO_PT, clase: 'C-3' }).vacio, 'Nada con esos filtros.');
  const hs = hojasPT(t, '', [], false), hoja = (n: string) => hs.find((q) => q.nombre === n)!; assert.deepEqual(['Camiones', 'Cargado sin salida', 'Despachado sin liberar', 'No coincide'].map((n) => hoja(n).filas.length), [2, 2, 2, 3]); assert.ok(hoja('Cargado sin salida').encabezado.includes('Cargado (kg)'));
});
test('en viaje sin hora ni marca: no prueba la salida, se nombra aparte y el lote sin liberar no desaparece', () => {
  const s = (etapa: string, enRuta: string | null = null) => ({ etapa, salida: salidaDe({ etapa, enRuta }) }), marca = viaje('0', { etapa: 'en_ruta', autorizada: true, salida: { en: h(10), por: 'porteria' } }, [{ en: h(11) }]);
  assert.deepEqual([sinComprobar(s('en_ruta').salida), sinComprobar(s('entregado').salida), sinComprobar(s('en_ruta', h(1)).salida), sinComprobar(s('cargado').salida), sinComprobar(salidaDe({ etapa: 'en_ruta', salida_porteria: h(1) }))], [true, true, false, false, false]);
  for (const etapa of ['en_ruta', 'entregado']) {
    const x = mirar([marca, viaje('1', s(etapa)), viaje('2', s(etapa, h(1)))], [lote('a', { estado: 'en_analisis' })]);
    assert.deepEqual([x.salio.get('p'), x.soloViaje.get('p'), x.inciertos.get('p'), x.porSalir.length], [200, 100, 100, 0], 'cada kilo en un solo lugar');
    assert.deepEqual(x.sinLiberar.map((q) => [q.viaje.id, q.sinHora, q.alSalir, q.despues]).filter((q) => q[0] === '1'), [['1', true, 'en_analisis', null]]);
    const c = x.cruces.find((q) => q.viaje.id === '1')!; assert.deepEqual([c.que, c.sinLiberar], [['Figura en viaje un lote que hoy Calidad no tiene liberado', 'Salida sin comprobar: ni hora ni marca de Portería'], 100]); assert.deepEqual(c.quien, ['Calidad', 'Portería', 'Logística']);
  }
  const l = mirar([viaje('1', s('en_ruta'))]); assert.deepEqual([l.sinLiberar.length, l.cruces.map((q) => q.que)], [0, [['Salida sin comprobar: ni hora ni marca de Portería']]], 'se reclama aunque Portería nunca haya marcado');
});
test('en viaje sin hora ni marca: pantalla y Excel lo separan de lo despachado, y nada más cambia', () => {
  // Al camión EJ-004, que Portería marcó, se le quita la marca y no tiene hora de viaje.
  const viajes = pt.viajes!.map((q) => (q.placa === 'EJ-004' ? { ...q, etapa: 'en_ruta', marco: null, autorizada: null, salida: salidaDe({ etapa: 'en_ruta' }) } : q)), x = con({ viajes }), kgDe = (y: typeof t, q: string) => tabla(q, y).filas.map((w) => [w[0]!.t, ...w.filter((z) => 'kg' in z).map((z) => z.kg)]), movido = suma(viajes.find((q) => q.placa === 'EJ-004')!.lineas.map((y) => y.kg));
  assert.ok(movido > 0); const antes = de(H).camion!, f = de(H, x).camion!; assert.deepEqual([f.salio, f.incierto, f.salio + f.incierto, f.sinLiberar, f.siguen, f.sinLiberarIncierto], [antes.salio - movido, movido, antes.salio, antes.sinLiberar, antes.siguen, 2000]);
  assert.match(camionDe(f).baja!.join(' '), /Salida sin comprobar, ni hora ni marca de Portería: /);
  const sin = tabla('sin-liberar', x).filas.find((q) => q[0]!.t === 'EJ-004')!; assert.deepEqual([sin[4]!.t, sin[5]!.t, sin[5]!.baja], ['Salida sin comprobar', 'No se sabe', ['Hoy: En análisis']]);
  const cruce = tabla('cruces', x).filas.find((q) => q[0]!.t === 'EJ-004')!; assert.ok(cruce.some((q) => q.t === 'Salida sin comprobar')); assert.ok(cruce.some((q) => q.t === 'Sin liberar hoy'));
  for (const w of tabla('contratos', x).filas) { const n = w.filter((q) => 'kg' in q).map((q) => q.kg!), a = tabla('contratos').filas.find((q) => q[0]!.t === w[0]!.t)!.filter((q) => 'kg' in q).map((q) => q.kg!); assert.equal(n[1]! + n[2]!, a[1]! + a[2]!); assert.deepEqual([n[0], n[3], n[4]], [a[0], a[3], a[4]]); }
  const foto = (y: typeof t) => [y.total, y.reservas, y.filas.map((q) => [q.nombre, q.kg, q.sinLiberar, q.libre, q.falta, q.hoy, q.clases, q.plan, q.entregas.map((e) => [e.id, e.kg, e.cargado, e.reserva, e.listo, e.envasar, e.espera, e.producir])])]; assert.deepEqual(foto(x), foto(t)); assert.deepEqual(tablasResumen(resumenInv(panel({ viajes }))!), tablasResumen(resumenInv(panel())!));
  assert.deepEqual(kgDe(x, 'camiones')[0]!.slice(1), [1500, 1500, antes.salio - movido, movido, 2000, 2000]);
  const hs = hojasPT(x, '', [], false), hoja = (n: string) => hs.find((q) => q.nombre === n)!; assert.ok(hoja('Camiones').encabezado.some((q) => /^Salida sin comprobar/.test(String(q)))); assert.ok(hoja('Pedidos').encabezado.some((q) => /^Salida sin comprobar/.test(String(q))));
  for (const n of ['Despachado sin liberar', 'No coincide']) assert.ok(hoja(n).filas.some((q) => q.join(' ').includes('Salida sin comprobar')), n);
});
