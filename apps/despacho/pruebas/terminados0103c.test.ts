/** Terminados, 01.03-C: seis vistas sobre un solo reparto. Cantidades inventadas: dos productos en sacos iguales, clases inversas, una reserva cargada en parte, un dictamen pendiente y un pedido sin especificar. */
import assert from 'node:assert/strict';
import test from 'node:test';
import type { Compromiso, Existencia } from '../src/lib/existencias.ts';
import { resumenInv, seccionesInv, terminadosPT } from '../src/lib/panel/inventarios.ts';
import { cuotasPendientes, kgDe, repartir } from '../src/lib/panel/repartoPT.ts';
import { NOMBRE_LINEA } from '../src/lib/panel/resumenInv.ts';
import { SIN_FILTRO_PT, hojasPT, leerTramo, lotesPT, tablasPT, tramoInicial } from '../src/lib/panel/tablasPT.ts';
import { VER_PT, bultos, leerVerPT, proyectar, topeDe, type FilaPT } from '../src/lib/panel/terminadosInv.ts';
import type { DatosPanel } from '../src/lib/panel/vistas.ts';
import { resumenFicticio } from './apoyo/resumenFicticio.ts';
import { conTerminados } from './apoyo/terminadosFicticio.ts';

const HOY = '2027-03-10', r = resumenFicticio(HOY), c = conTerminados(r, HOY), d = r.panel({ inventario: c.inventario, almacen: c.almacen }), t = terminadosPT(d)!, ve = resumenInv(d)!.ventas!, suma = (xs: number[]) => xs.reduce((s, x) => s + x, 0);
const de = (n: string, x = t) => x.filas.find((f) => f.nombre === n)!, H = NOMBRE_LINEA.harina!, L = NOMBRE_LINEA.leche!, a7 = { desde: HOY, hasta: topeDe(HOY, 7), libera: null, acepta: 0 }, a15 = { ...a7, hasta: topeDe(HOY, 15) }, pr = (f: FilaPT, x: Partial<typeof a7> | { libera: number } = {}) => proyectar(f, { ...a7, ...x });
const con = (y: Partial<DatosPanel['almacen'] & object>, z: Partial<DatosPanel['inventario'] & object> = {}) => terminadosPT(r.panel({ inventario: { ...c.inventario, ...z } as never, almacen: { ...c.almacen, ...y } as never }))!;

test('un producto por fila: dos productos en sacos iguales no se juntan y el total es su suma', () => {
  assert.deepEqual([de(H).kg, de(L).kg, t.total.kg], [101500, 48000, 149500]); assert.deepEqual([suma(t.fichas.filter((l) => l.base === de(H).id).map((l) => l.kg)), t.fichas.length], [101500, 9]);
  const m = tablasPT(t, 'decisiones', '').find((x) => x.id === 'matriz')!; assert.equal(m.filas.length, 3); assert.equal(m.filas.at(-1)![1]!.kg, 149500);
});
test('Resumen, Terminados y Compromisos dicen la misma cifra de lo libre, lo asignado y lo que falta', () => {
  assert.deepEqual([t.total.libre, t.total.falta!.total], [ve.total.libre, ve.brecha.conLiberado]);
  const cs = seccionesInv('compromisos', d), valor = cs[0]!.indicadores![0]!.valor, hz = cs[2]!.tablas!.find((x) => x.id === 'horizontes')!; assert.equal(valor, t.total.libre.min); const paso = (x: string) => cs[0]!.tablas![0]!.filas.find((y) => y[0]!.t === x)?.[1]!.v; assert.deepEqual([paso('Lo que podría tomar un pedido sin especificar'), paso('Disponible para ventas nuevas'), paso('Como máximo')], [-ve.total.condicionado, t.total.libre.min, t.total.libre.max]); assert.equal(hz.filas.length, 8);
  assert.equal(cs[0]!.tablas![0]!.filas.find((f) => f[0]!.t === 'Disponible para ventas nuevas')![1]!.v, t.total.libre.min); assert.equal(seccionesInv('terminados', d)[0]!.tablas![0]!.filas.at(-1)![1]!.v, 149500);
});
test('cada kilo de un pedido está en un solo lugar y ningún lote se reparte dos veces', () => {
  for (const f of t.filas) for (const e of f.entregas) assert.equal(e.reserva + e.listo + e.envasar + e.espera + e.producir, e.kg, e.id);
  const usado = new Map<string, number>(); for (const f of t.filas) for (const e of f.entregas) for (const x of e.lotes) usado.set(x.lote, (usado.get(x.lote) ?? 0) + x.kg); for (const [k, kg] of usado) { const l = t.fichas.find((x) => x.id === k)!; assert.ok(kg <= l.kg - (l.reservado ?? 0), l.codigo); }
});
test('harina: preparado, por envasar y pendiente por fecha; producir depende de cuánto libere Calidad', () => {
  const f = de(H), e = (v: string) => f.entregas.find((x) => x.venta === v)!; assert.deepEqual([e('PED-EP-1').reserva, e('PED-EP-2').listo, e('PED-EP-2').envasar, e('PED-EP-3').envasar], [1000, 500, 39500, 40500]);
  assert.deepEqual([pr(f, { libera: 0 }).requerida, pr(f).requerida, pr(f, { libera: 12000 }).requerida, pr(f, { libera: 999999 }).requerida], [49500, 29500, 37500, 29500], 'sin liberar, liberando todo y en parte');
  const p = pr(f); assert.deepEqual([p.anterior, p.tramo, p.acumulado, p.preparado, p.envasar], [1000, 130000, 131000, 1500, 80000]); assert.deepEqual([p.plan, p.brecha], [18000, 11500], 'el plan solo baja lo que falta programar'); assert.equal(p.cierta, '2027-03-12');
  assert.equal(f.cuenta!.reserva, 1000, 'lo que ya se cargó no vuelve a restarse'); assert.equal(f.entregas.find((x) => x.venta === 'PED-EP-1')!.cargado, 4000);
});
test('soya: una clase no cubre a otra, tampoco la inversa; una entrega fuera de 7 días entra en 15', () => {
  const f = de(L), k = (n: string) => f.clases.find((x) => x.clase === n)!; assert.deepEqual([k('C-1:C-2').kg, k('C-2:C-1').kg, k('C-3').faltante, k('C-1').faltante], [5000, 9000, 56000, 0]);
  assert.deepEqual([pr(f).producir, proyectar(f, a15).producir], [0, 56000]); assert.equal(topeDe(HOY, 1), HOY, 'hoy es un día'); assert.equal(topeDe(HOY, 7), '2027-03-16', 'siete días son hoy y los seis que siguen');
});
test('un pedido sin clase ni presentación deja lo libre en un rango, con su causa, y no entra en lo que hay que producir', () => {
  const f = de(L); assert.deepEqual([f.libre, f.validar], [{ min: 0, max: 44000 }, true]); assert.match(f.limites[0]!.que, /PED-EP-5 no dice la clase ni la presentación/);
  for (const x of f.clases.filter((y) => !y.falta)) assert.ok(x.libre.min === 0 && x.libre.max <= x.kg); const cero = proyectar(f, a15), veinte = proyectar(f, { ...a15, acepta: 20000 }); assert.deepEqual([cero.sinEspecificar, cero.posible, cero.sinCubrir, cero.libre], [45000, 44000, 45000, 44000]); assert.deepEqual([veinte.sinCubrir, veinte.libre, veinte.requerida], [25000, 24000, cero.requerida]);
  assert.equal(proyectar(f, { ...a15, acepta: 1e9 }).sinCubrir, 1000, 'nunca acepta más de lo que hay preparado');
});
test('el contrato no se atribuye entero a la primera carga; si la fecha es el fin del plazo, se avisa lo que el cronograma pide antes', () => {
  const f = de(L); assert.deepEqual(f.entregas.filter((e) => e.venta === 'PED-EP-5').map((e) => [e.fecha, e.kg]), [['2027-03-05', 15000], ['2027-03-10', 15000], ['2027-03-11', 15000], ['2027-04-09', 105000]]);
  const p = f.pedidos.find((x) => x.venta === 'PED-EP-4')!; assert.deepEqual([p.entregas.length, p.fecha, p.antes.map((x) => x.kg)], [1, '2027-03-18', [20000, 40000]]); assert.ok(t.asuntos.some((x) => x.id.startsWith('cronograma-') && x.nivel === 2));
  assert.deepEqual(cuotasPendientes([{ numero: 1, kg: 100, carga: null, entrega: '2027-01-01' }, { numero: 2, kg: 100, carga: null, entrega: '2027-01-02' }], 130).map((x) => [x.numero, x.kg]), [[2, 70]], 'lo cargado cubre las primeras entregas');
});
test('despachar hoy exige respaldo: asignado en libros no es comprobado', () => {
  const h = de(H).hoy!; assert.deepEqual([h.debe, h.kg, h.comprobado], [41000, 1500, 0]); assert.deepEqual(h.faltan, ['análisis registrado', 'certificado emitido', 'conteo físico vigente']);
  const s = de(L); assert.deepEqual([s.hoy!.debe, s.hoy!.sinDefinir], [30000, 30000]); assert.deepEqual(s.entregas.find((e) => e.venta === 'PED-EP-4')!.evidencia, { kg: 4000, comprobado: 4000, faltan: [] }, 'con análisis, certificado y conteo sí');
  const cal = c.almacen.calidad!, papel = con({ calidad: { ...cal, certificados: new Map([[c.lote('EP-HS').id, { numero: 'CC-EP-2', emitido: null }]]) } }); assert.deepEqual(de(H, papel).hoy!.faltan, ['análisis registrado', 'conteo físico vigente'], 'un certificado solo no libera');
});
test('Calidad: liberado sin análisis y pendiente de dictamen son dos cifras; un silo no compensa a otro', () => {
  assert.deepEqual([de(H).sinAnalisis, de(H).sinLiberar], [1500, 20000]); const ts = tablasPT(t, 'calidad', de(H).id), silos = ts.find((x) => x.id === 'silos')!, total = silos.filas.at(-1)!; assert.deepEqual([total[1]!.kg, total[4]!.kg, total[5]!.kg], [100000, 28500, 14500]); assert.match(ts.find((x) => x.id === 'dictamenes')!.nota!, /1\.500 kg están liberados sin un análisis registrado: es otra cosa que los 20\.000 kg/);
  assert.ok(ts.some((x) => x.id === 'politica' && x.filas.length >= 2)); assert.deepEqual(t.asuntos.slice(0, 2).map((x) => x.id.split('-')[0]), ['exceso', 'sin']); assert.ok(t.asuntos.every((x, i) => !i || x.nivel >= t.asuntos[i - 1]!.nivel));
});
test('envasado: bultos completos y remanente; sin capacidad de envasado no se inventan horas', () => {
  assert.deepEqual([bultos(12030, 50), bultos(2500, 1200), bultos(10, null), bultos(0.3 * 3, 0.3)], [{ completos: 240, resto: 30 }, { completos: 2, resto: 100 }, null, { completos: 3, resto: 0 }]);
  const x = tablasPT(t, 'pedidos', '').find((y) => y.id === 'envasado')!; assert.deepEqual(x.filas.map((f) => [f[0]!.t, f[4]!.kg, f[5]!.kg]), [['PED-EP-2', 39500, 39500], ['PED-EP-3', 90000, 40500], ['PED-EP-4', 56000, 0]]); assert.ok(x.filas.every((f) => f.at(-1)!.t === 'Sin capacidad verificada'));
});
test('rotación: salidas netas de devoluciones, desde el día siguiente al inventario inicial; edad y turno por vencimiento', () => {
  const q = de(L).rotacion!, z = q.find((x) => x.clase === null)!, uno = q.find((x) => x.clase === 'C-1')!; assert.deepEqual([z.desde, z.hasta, z.dias, z.despachado, z.conSalida, z.facturado], ['2027-02-09', '2027-03-09', 29, 10000, 1, 12000]); assert.equal(uno.facturado, null); assert.ok(Math.abs(uno.cobertura! - 87) < 1e-9);
  const l = (k: string) => t.fichas.find((x) => x.codigo === k)!; assert.deepEqual([l('EP-L1').edad, l('EP-L1').restan, l('EP-H1').turno, l('EP-H3').turno, l('EP-H4').turno], [170, 10, 1, 3, null]); assert.equal(l('EP-HS').salio, true);
  assert.equal(de(H, con({ terminados: { ...c.almacen.terminados!, movimientos: null } })).rotacion, null);
});
test('una fuente que falta se nombra y no se vuelve cero', () => {
  const sin = con({ terminados: { pedidos: null, reservas: null, movimientos: null, facturado: null } }); assert.deepEqual(sin.sinLeer.slice(-4), ['Cronograma de los pedidos', 'Reservas formales', 'Salidas de producto terminado', 'Facturación']); assert.match(tablasPT(sin, 'pedidos', '').find((x) => x.id === 'reservas')!.vacio, /sin dato, no es ninguna/); assert.match(tablasPT(sin, 'rotacion', '').find((x) => x.id === 'rotacion')!.vacio, /no es cero/);
  const ciega = con({}, { compromisos: null }); assert.deepEqual([de(H, ciega).hoy, de(H, ciega).falta, ciega.total.validar], [null, null, true]); assert.match(tablasPT(ciega, 'pedidos', '')[0]!.vacio, /No se pudieron leer los pedidos/);
  assert.equal(de('Otro terminado de ejemplo').kg, 0, 'el que no tiene actividad se puede consultar'); assert.ok(!tablasPT(t, 'decisiones', '').some((x) => JSON.stringify(x).includes('Otro terminado')));
});
test('las seis vistas y el Excel: filas completas, kilos como números y solo el producto elegido', () => {
  assert.equal(VER_PT.length, 6); assert.equal(leerVerPT('nada'), 'decisiones');
  for (const id of ['', de(H).id, de(L).id]) for (const w of VER_PT) for (const x of tablasPT(t, w.id, id)) { for (const f of x.filas) assert.equal(f.length, x.cols.length, `${w.id}, ${x.id}`); assert.doesNotMatch(JSON.stringify(x), /undefined|NaN|\[object/, x.id); }
  const hs = hojasPT(t, de(H).id, ['Prueba'], false); assert.equal(hs[0]!.nombre, 'Resumen'); assert.equal(new Set(hs.map((h) => h.nombre)).size, hs.length); assert.ok(hs.every((h) => h.nombre.length <= 31 && h.filas.every((f) => f.length <= h.encabezado.length))); assert.ok(!JSON.stringify(hs).includes('EP-L1') && !JSON.stringify(hs).includes(L), 'no viaja otro producto');
  const lotes = hs.find((h) => h.nombre === 'Lotes')!, col = lotes.encabezado.indexOf('En libros (kg)'); assert.equal(suma(lotes.filas.map((f) => f[col] as number)), 101500); const enT = hojasPT(t, '', [], true).find((h) => h.nombre === 'Resumen')!; assert.equal(enT.filas.at(-1)![enT.encabezado.indexOf('En libros (t)')], 149.5);
});
test('los filtros de lotes y el plazo de la dirección no inventan nada', () => {
  assert.equal(lotesPT(t, '', { ...SIN_FILTRO_PT, clase: 'C-2:C-1' }).length, 1); assert.deepEqual(lotesPT(t, '', { ...SIN_FILTRO_PT, estado: 'sin-analisis' }).map((l) => l.codigo), ['EP-HS']); assert.equal(lotesPT(t, de(H).id, { ...SIN_FILTRO_PT, clase: 'C-1' }).length, 0);
  const q = (o: Record<string, string>) => leerTramo((k) => o[k], HOY); assert.deepEqual(q({}), tramoInicial(HOY)); assert.equal(q({ tramo: 'rango', tdesde: '2027-03-20', thasta: '2027-03-01' }).clave, '7'); assert.deepEqual([q({ tramo: 'rango', tdesde: '2027-03-01', thasta: '2027-03-20' }).hasta, q({ libera: 'x' }).libera, q({ libera: '-4' }).libera, q({ libera: '5000' }).libera], ['2027-03-20', null, 0, 5000]);
});
test('el reparto busca lo más que pueden tomar los pedidos sin definir, sin quitarle nada a los definidos', () => {
  const e = (id: string, producto_id: string, kg: number, vence: string, y: object = {}) => ({ lote_id: id, codigo: id, producto_id, producto: producto_id, presentacion: 'saco_50', kg_unidad: 50, nave: null, vence, impedimento: null, fisico_kg: kg, retenido_kg: 0, reservado_kg: 0, disponible_kg: kg, en_carga_kg: 0, sin_respaldo_kg: 0, ...y }) as unknown as Existencia, v = (id: string, producto_id: string, presentacion: string | null, kg: number, fecha = '2027-01-01') => ({ tipo: 'pedido', id, linea_id: null, venta: id, producto_id, producto: producto_id, presentacion, fecha, prioridad: 'normal', reservado_kg: 0, por_reservar_kg: kg }) as unknown as Compromiso;
  const bases = new Map([['p', 'p'], ['a', 'p'], ['b', 'p']]), ex = [e('l1', 'a', 100, '2027-02-01'), e('l2', 'a', 100, '2027-03-01', { presentacion: 'saco_40' })];
  // El primero toma el lote que vence antes; el segundo solo puede usar ese: hay que correr al primero.
  const x = repartir(ex, [v('u1', 'p', null, 100), v('u2', 'p', 'saco_50', 100, '2027-01-02')], bases); assert.equal(suma(x.sobra.map((q) => q.posible)), 200); assert.deepEqual(x.pedidos.map((q) => kgDe(q.tramos[0]!.listo)), [100, 100]);
  const y = repartir(ex, [v('u1', 'p', null, 500), v('d1', 'a', 'saco_50', 100, '2027-06-01')], bases); assert.deepEqual(y.pedidos.map((q) => [q.definido, kgDe(q.tramos[0]!.listo)]), [[false, 100], [true, 100]], 'el definido no pierde su producto aunque venza después');
});
