/** Las cinco correcciones de la auditoría de Terminados (01.03-C): cronograma, alertas por entrega, Calidad y despacho, plan por clase y fecha, y Excel con filtros. Cantidades inventadas. */
import assert from 'node:assert/strict';
import test from 'node:test';
import type { CuotaPT, OrigenPT, PlanInsumos } from '../src/lib/panel/almacen.ts';
import { resumenInv, seccionesInv, tablasResumen, terminadosPT } from '../src/lib/panel/inventarios.ts';
import { cubrirPlan, type PlanPT } from '../src/lib/panel/planPT.ts';
import { cuotasPendientes } from '../src/lib/panel/repartoPT.ts';
import { cargadoDe, documentosDe, exigidos, respaldoDe, type CamionPT, type MisionPT, type Requisito } from '../src/lib/panel/respaldoPT.ts';
import { NOMBRE_LINEA } from '../src/lib/panel/resumenInv.ts';
import { SIN_FILTRO_PT, hojasPT, leerFiltroPT, tablasPT, tramoInicial, type FiltroPT } from '../src/lib/panel/tablasPT.ts';
import { faltaPT, proyectar, textoPaso, topeDe } from '../src/lib/panel/terminadosInv.ts';
import type { DatosPanel } from '../src/lib/panel/vistas.ts';
import { mas } from './apoyo/panelFicticio.ts';
import { resumenFicticio } from './apoyo/resumenFicticio.ts';
import { conTerminados } from './apoyo/terminadosFicticio.ts';

const HOY = '2027-03-10', r = resumenFicticio(HOY), c = conTerminados(r, HOY), H = NOMBRE_LINEA.harina!, L = NOMBRE_LINEA.leche!, pt = c.almacen.terminados!, suma = (xs: number[]) => xs.reduce((s, x) => s + x, 0);
const panel = (y: Partial<DatosPanel['almacen'] & object> = {}, z: object = {}) => r.panel({ inventario: { ...c.inventario, ...z } as never, almacen: { ...c.almacen, ...y } as never }), con = (...x: Parameters<typeof panel>) => terminadosPT(panel(...x))!, t = con(), de = (n: string, x = t) => x.filas.find((f) => f.nombre === n)!;
const cuota = (numero: number, kg: number, d: number, y: Partial<CuotaPT> = {}): CuotaPT => ({ numero, kg, carga: null, entrega: mas(HOY, d), cargado: 0, cumplida: false, documentos: [], ...y });
/** El pedido 4 pide 60.000 kg de la clase C-3. */
const PED4 = [...pt.pedidos!].find(([, p]) => p.codigo === 'PED-EP-4')![0], con4 = (cuotas: CuotaPT[], y: object = {}, compromiso: object = {}, almacen: object = {}) => con({ ...almacen, terminados: { ...pt, pedidos: new Map([...pt.pedidos!].map(([k, p]) => [k, k === PED4 ? { ...p, cuotas, ...y } : p])) } }, { compromisos: c.inventario.compromisos!.map((x) => (x.id === PED4 ? { ...x, ...compromiso } : x)) }), suyas = (x: typeof t) => de(L, x).entregas.filter((e) => e.venta === 'PED-EP-4');

// ───────── 1. Cronograma ─────────
test('cronograma: cada camión descuenta su propia entrega, una sola vez, aunque se carguen en otro orden', () => {
  assert.deepEqual(cuotasPendientes([cuota(1, 100, 0), cuota(2, 100, 1, { cargado: 100 }), cuota(3, 100, 2, { cargado: 40 })], 140).map((x) => [x.numero, x.kg]), [[1, 100], [3, 60]], 'la primera sigue pendiente aunque la segunda ya salió');
  assert.deepEqual(cuotasPendientes([cuota(1, 100, 0, { cargado: 95, cumplida: true }), cuota(2, 100, 1)], 95).map((x) => [x.numero, x.kg]), [[2, 100]], 'la que se dio por cumplida no debe nada');
  assert.deepEqual(cuotasPendientes([cuota(1, 100, 0), cuota(2, 100, 1)], 130).map((x) => [x.numero, x.kg]), [[2, 70]], 'lo cargado sin decir a qué entrega cubre las primeras');
  assert.deepEqual(cuotasPendientes([cuota(1, 100, 5), cuota(2, 100, 1)], 0).map((x) => x.numero), [2, 1], 'manda la fecha vigente, no el número');
});
test('cronograma: el contrato da la referencia y el cronograma da la demanda, el faltante, el envasado y el vencimiento', () => {
  const x = con4([cuota(1, 20000, -2, { cargado: 20000 }), cuota(2, 10000, 2), cuota(3, 30000, 20)], {}, { cargado_kg: 20000, por_reservar_kg: 40000 }), es = suyas(x);
  assert.deepEqual(es.map((e) => [e.numero, e.fecha, e.kg, e.listo, e.producir, e.vencida, e.fueraDePlazo, e.final]), [[2, mas(HOY, 2), 10000, 4000, 6000, false, false, mas(HOY, 8)], [3, mas(HOY, 20), 30000, 0, 30000, false, true, mas(HOY, 8)]]);
  const f = de(L, x), p = (n: number) => proyectar(f, { desde: HOY, hasta: topeDe(HOY, n), libera: null, acepta: 0 }).producir; assert.deepEqual([p(1), p(7), p(15), p(30)], [0, 6000, 6000, 36000]);
  const a = x.asuntos.find((q) => q.id.startsWith('plazo-'))!; assert.deepEqual([a.nivel, a.kg, a.fecha], [4, 30000, mas(HOY, 20)]); assert.match(tablasPT(x, 'pedidos', f.id)[0]!.nota!, /El vencimiento contractual es una referencia aparte/);
});
test('cronograma: lo que pasa del cronograma queda sin fecha y se dice; sin cronograma vale el contrato, con su nombre', () => {
  const x = con4([cuota(1, 50000, 2)]), es = suyas(x); assert.deepEqual(es.map((e) => [e.segun, e.fecha, e.kg]), [['cronograma', mas(HOY, 2), 50000], ['sin-fecha', null, 10000]]); assert.ok(x.asuntos.some((a) => a.id.startsWith('calendario-') && a.kg === 10000 && /Vencimiento contractual/.test(a.causa))); assert.match(tablasPT(x, 'proyeccion', de(L).id)[0]!.nota!, /10\.000 kg no tienen fecha/);
  const agotado = suyas(con4([cuota(1, 50000, -2, { cargado: 50000, cumplida: true })], {}, { cargado_kg: 50000, por_reservar_kg: 10000 })); assert.deepEqual(agotado.map((e) => [e.segun, e.fecha, e.kg]), [['sin-fecha', null, 10000]], 'con el cronograma cumplido no se vuelve al contrato');
  assert.deepEqual(suyas(con4([])).map((e) => [e.segun, e.fecha, e.kg]), [['contrato', mas(HOY, 8), 60000]]);
  assert.ok(suyas(con({ terminados: { ...pt, pedidos: null } })).every((e) => e.segun === 'sin-leer'));
});
test('cronograma: Resumen, Terminados y Compromisos cuentan las mismas entregas', () => {
  const d = panel(), v = resumenInv(d)!, filas = tablasResumen(v).find((x) => x.id === 'cobertura-pedidos')!.filas, n = suma(t.filas.map((f) => f.entregas.length)); assert.equal(filas.length, n); assert.equal(suma(filas.map((f) => f[4]!.v as number)), v.ventas!.demanda);
  assert.equal(seccionesInv('compromisos', d).at(-1)!.tablas!.find((x) => x.id === 'pedidos-inventario')!.filas.length, n);
});

// ───────── 2. Alertas ─────────
test('alertas: una fila por pedido y fecha, con los kilos de esa entrega; ninguna junta las siguientes', () => {
  const p = (id: string, x = t) => x.asuntos.filter((a) => a.id.startsWith(id) && a.pedido === PED4).map((a) => [a.fecha, a.kg]); assert.deepEqual(p('producir-'), [[mas(HOY, -2), 16000], [mas(HOY, 2), 40000]]);
  assert.deepEqual(t.asuntos.filter((a) => a.id.startsWith('definir-')).map((a) => [a.fecha, a.kg, a.nivel]), [[mas(HOY, -5), 15000, 2], [HOY, 15000, 2], [mas(HOY, 1), 15000, 3]]); assert.ok(t.asuntos.some((a) => a.kg === 15000 && /define otra entrega posterior/.test(a.causa)), 'la que falta se nombra sin sumar sus kilos');
  assert.equal(new Set(t.asuntos.map((a) => a.id)).size, t.asuntos.length);
  for (const f of t.filas) for (const [k, campo] of [['envasar', 'envasar'], ['dictaminar', 'espera']] as const) assert.equal(suma(t.asuntos.filter((a) => a.base === f.id && a.id.startsWith(`${k}-`)).map((a) => a.kg!)), suma(f.entregas.filter((e) => e.definido).map((e) => e[campo])), `${f.nombre}, ${k}`);
});
test('alertas: la siguiente acción dice los kilos de su fecha y aparte los de las otras', () => {
  const p = de(H).pasos.find((x) => x.que.startsWith('Envasar'))!; assert.deepEqual([p.fecha, p.otras], [HOY, 40500]); assert.match(textoPaso(p), /^Envasar 39\.500.kg para pedidos\. Entrega del 10\/03\/2027\. En otras fechas: 40\.500.kg$/);
  const q = de(L).pasos.find((x) => x.que.startsWith('Programar'))!; assert.deepEqual([q.fecha, q.otras], [mas(HOY, -2), 40000]);
});

// ───────── 3. Calidad y despacho ─────────
const O: OrigenPT = { id: 'o', codigo: 'EP-O', analisis: '2027-03-01T10:00:00Z', entrada: '2027-03-01T09:00:00Z', aceptado: null };
test('respaldo: propio, de origen aceptado, de origen por aceptar y ninguno son cosas distintas', () => {
  const no = { hayAnalisis: false, alDia: null }; assert.deepEqual([respaldoDe({ hayAnalisis: true, alDia: true }, []), respaldoDe({ hayAnalisis: true, alDia: false }, [O]), respaldoDe({ hayAnalisis: true, alDia: null }, []), respaldoDe(no, [O]), respaldoDe(no, [{ ...O, aceptado: true }]), respaldoDe(no, []), respaldoDe(no, null), respaldoDe({ hayAnalisis: null, alDia: null }, [O])], ['propio', 'anterior', 'anterior', 'por-aceptar', 'aceptado', 'ninguno', 'sin-leer', 'sin-leer']);
  assert.deepEqual([respaldoDe(no, [{ ...O, entrada: '2027-03-02T09:00:00Z' }]), respaldoDe(no, [O, { ...O, id: 'p', analisis: null }]), respaldoDe(no, [{ ...O, aceptado: true }, O])], ['origen-sin', 'origen-sin', 'por-aceptar'], 'un origen sin cubrir corta la cadena');
  assert.deepEqual(['EP-HS', 'EP-L3', 'EP-L4'].map((k) => t.fichas.find((l) => l.codigo === k)!.respaldo), ['por-aceptar', 'anterior', 'propio']); assert.deepEqual(de(H).respaldos.map((x) => [x.que, x.kg]), [['propio', 80000], ['por-aceptar', 1500]]);
  assert.ok(t.asuntos.some((a) => a.id === `anterior-${de(L).id}` && a.kg === 9000)); assert.match(t.asuntos.find((a) => a.id.startsWith('sin-analisis'))!.causa, /1\.500.kg tienen un análisis de origen que Calidad no aceptó/);
});
test('despacho: solo se comprueba lo contado, y el mismo saco no respalda a dos entregas', () => {
  const medidas = (kg: number) => [{ ...c.almacen.medidas![0]!, kg }], ev = (kg: number, cuotas = [cuota(1, 1500, -2, { documentos: ['factura'] }), cuota(2, 58500, 0, { documentos: ['factura'] })]) => suyas(con4(cuotas, {}, {}, { medidas: medidas(kg) })).map((e) => [e.evidencia.kg, e.evidencia.comprobado, e.evidencia.corto]);
  assert.deepEqual(ev(2000), [[1500, 1500, 0], [2500, 500, 2000]]); assert.deepEqual(ev(4000), [[1500, 1500, 0], [2500, 2500, 0]]); assert.deepEqual(ev(9000), [[1500, 1500, 0], [2500, 2500, 0]], 'contar de más no agrega producto');
  assert.deepEqual(suyas(con({ medidas: [] }))[0]!.evidencia, { kg: 4000, producto: 0, comprobado: 0, corto: 0, docs: [], faltan: ['conteo físico vigente'] });
});
test('despacho: un análisis viejo, un documento o un certificado que falta dejan «Por comprobar»', () => {
  const cal = c.almacen.calidad!, l4 = c.lote('EP-L4').id, cubre = (x: typeof t) => tablasPT(x, 'pedidos', de(L).id)[0]!.filas.find((f) => f[0]!.t === 'PED-EP-4')!.at(-1)!, solo = (y: object) => [cuota(1, 3900, 0, { documentos: ['factura'], ...y }), cuota(2, 56100, 2)];
  assert.equal(cubre(con4(solo({}))).t, 'Cubierto y comprobado'); const viejo = con4(solo({}), {}, {}, { calidad: { ...cal, analisis: new Map([...cal.analisis, [l4, { n: 1, ultimo: `${mas(HOY, -21)}T15:00:00Z`, fuera: 0 }]]) } }); assert.equal(cubre(viejo).t, 'Por comprobar'); assert.deepEqual(suyas(viejo)[0]!.evidencia.faltan, ['análisis posterior al último ingreso']);
  const sinDoc = con4(solo({ documentos: [] })), e = suyas(sinDoc)[0]!.evidencia; assert.equal(cubre(sinDoc).t, 'Por comprobar'); assert.deepEqual([e.producto, e.comprobado, faltaPT(e)], [3900, 0, ['documentos de salida: factura']]);
  const sinPapel = { calidad: { ...cal, certificados: new Map() } }, pide = { exige: ['certificado_analisis', 'factura'] }; assert.equal(cubre(con4(solo({}), {}, {}, sinPapel)).t, 'Cubierto y comprobado', 'si el pedido no lo pide, no se exige'); assert.deepEqual(suyas(con4(solo({}), pide, {}, sinPapel))[0]!.evidencia.faltan, ['certificado de análisis, que pide el pedido']); assert.equal(cubre(con4(solo({}), pide)).t, 'Cubierto y comprobado');
  assert.deepEqual(suyas(con4(solo({}), { exige: null }))[0]!.evidencia.faltan, ['saber qué documentos pide su salida']);
  assert.deepEqual(JSON.stringify(c.inventario.existencias), JSON.stringify(conTerminados(r, HOY).inventario.existencias), 'nada de esto cambia un estado ni una existencia');
});
test('documentos: los que pide el destino y el cliente, y solo si los tienen todos los camiones por salir', () => {
  const q = (documento: string, alcance: string, y: Partial<Requisito> = {}): Requisito => ({ documento, alcance, pais: null, cliente_id: null, requerido: true, ...y }), rs = [q('factura', 'todos'), q('dex', 'internacional'), q('guia', 'pais', { pais: 'PE' }), q('certificado_analisis', 'cliente', { cliente_id: 'a' }), q('factura', 'cliente', { cliente_id: 'b', requerido: false })];
  assert.deepEqual([exigidos(rs, { cliente: 'a', pais: null }), exigidos(rs, { cliente: 'b', pais: 'PE' })], [['certificado_analisis', 'factura'], ['dex', 'guia']]);
  const k = (id: string, y: Partial<CamionPT> = {}): CamionPT => ({ id, tramo: 1, etapa: 'programado', kg_lotes: null, peso_bruto_kg: null, tara_kg: null, toneladas_cargadas: 5, ...y }), doc = (tipo: string, asignacion_id: string | null = null, etiqueta: string | null = null) => ({ tipo, etiqueta, asignacion_id, reemplazado_por: null }), m = (asignaciones: CamionPT[], documentos: MisionPT['documentos'] = []): MisionPT => ({ etapa: 'programado', asignaciones, documentos });
  assert.equal(cargadoDe([m([k('1', { kg_lotes: 100 }), k('2', { peso_bruto_kg: 300, tara_kg: 100 }), k('3', { etapa: 'cargado' }), k('4'), k('5', { kg_lotes: 9, tramo: 2 }), k('6', { kg_lotes: 9, etapa: 'cancelado' })])]), 5300);
  assert.deepEqual(documentosDe([m([k('1'), k('2')], [doc('factura'), doc('guia', '1'), doc('otro', null, 'lista_empaque')])]), ['factura', 'lista_empaque']); assert.deepEqual([documentosDe([]), documentosDe([m([k('1', { kg_lotes: 5, salida_porteria: '2027-03-09T15:00:00Z' })], [doc('factura')])]), documentosDe([m([k('1', { kg_lotes: 5, etapa: 'en_ruta' })], [doc('factura')])])], [[], [], []], 'los papeles de un camión que ya salió no sirven al que falta');
  assert.deepEqual([documentosDe([m([k('1', { kg_lotes: 5, etapa: 'cargado' })], [doc('factura')])]), documentosDe([m([k('1', { kg_lotes: 5, etapa: 'cargado' }), k('2')], [doc('factura', '2')])]), documentosDe([m([k('1', { kg_lotes: 5, etapa: 'en_ruta' }), k('2')], [doc('factura', '2')])])], [['factura'], [], ['factura']], 'un camión cargado que no salió sigue sujeto a sus documentos');
});

// ───────── 4. Plan ─────────
const plan = (fecha: string, kg: number, producto_id = 'a', sinClase = false): PlanPT => ({ fecha, kg, producto_id, clase: producto_id, sinClase }), pide = (id: string, fecha: string, kg: number, producto_id = 'a') => ({ id, fecha, kg, producto_id });
test('plan: ni una producción posterior ni la de otra clase tapan un faltante, y cada kilo se usa una vez', () => {
  const x = cubrirPlan([pide('1', '2027-03-12', 100), pide('2', '2027-03-15', 100), pide('3', '2027-03-15', 50, 'b')], [plan('2027-03-11', 60), plan('2027-03-12', 30), plan('2027-03-20', 500), plan('2027-03-10', 40, 'c'), plan('2027-03-10', 900, 'a', true)]);
  assert.deepEqual(x.get('1'), { aTiempo: 60, mismoDia: 0, despues: 40, sinProgramar: 0, tarde: '2027-03-20' }); assert.deepEqual(x.get('2'), { aTiempo: 30, mismoDia: 0, despues: 70, sinProgramar: 0, tarde: '2027-03-20' }); assert.deepEqual(x.get('3'), { aTiempo: 0, mismoDia: 0, despues: 0, sinProgramar: 50, tarde: null });
  const y = cubrirPlan([pide('1', '2027-03-12', 100), pide('2', '2027-03-15', 100)], [plan('2027-03-12', 100)]); assert.deepEqual([y.get('1')!.mismoDia, y.get('2')!.aTiempo], [0, 100], 'lo que puede llegar a tiempo se asigna antes que lo dudoso');
});
test('plan: en Proyección las cuatro partes suman lo que hay que producir, y lo que no dice la clase no cuenta', () => {
  const C3 = c.lote('EP-L4').producto_id, C1 = c.lote('EP-L1').producto_id, linea = c.almacen.detalle!.lineas![1]!.id, conPlan = (dias: PlanInsumos['dias']) => con({ detalle: { ...c.almacen.detalle!, plan: { ...c.almacen.detalle!.plan!, dias } } }), dia = (producto_id: string, d: number, kg: number) => ({ linea_id: linea, producto_id, fecha: mas(HOY, d), kg }), S = { desde: HOY, hasta: topeDe(HOY, 7), libera: null, acepta: 0 };
  const x = conPlan([dia(C3, 1, 10000), dia(C3, 2, 5000), dia(C3, 4, 90000), dia(C1, 1, 70000), dia(de(L).id, 1, 8000)]), p = proyectar(de(L, x), S); assert.deepEqual([p.requerida, p.plan, p.brecha, p.planSinClase], [56000, { aTiempo: 10000, mismoDia: 5000, despues: 41000, sinProgramar: 0 }, 46000, 8000]); for (const q of p.detalle) assert.equal(q.plan!.aTiempo + q.plan!.mismoDia + q.plan!.despues + q.plan!.sinProgramar, q.kg);
  assert.deepEqual(x.asuntos.filter((a) => a.id.startsWith('producir-') && a.pedido === PED4).map((a) => [a.fecha, a.kg]), [[mas(HOY, -2), 16000], [mas(HOY, 2), 30000]], 'la alerta baja solo por lo que llega a tiempo');
  const tb = tablasPT(x, 'proyeccion', de(L).id).find((q) => q.id === 'plan')!; assert.deepEqual(tb.filas.map((f) => f.at(-1)!.t), ['No alcanza a tiempo', 'No alcanza a tiempo']); assert.match(tb.nota!, /8\.000 kg sin la clase/); assert.equal(tablasPT(conPlan([dia(C3, -3, 16000), dia(C3, 1, 40000)]), 'proyeccion', de(L).id).find((q) => q.id === 'plan')!.filas[0]!.at(-1)!.t, 'Cubierta si se cumple el plan');
  const sin = con({ detalle: { ...c.almacen.detalle!, plan: null } }), ps = proyectar(de(L, sin), S); assert.deepEqual([ps.plan, ps.brecha], [null, null]); assert.ok(tablasPT(sin, 'proyeccion', de(L).id).find((q) => q.id === 'plan')!.filas.every((f) => f.at(-1)!.t === 'Sin leer el plan'));
});

// ───────── 5. Excel ─────────
test('Excel: sale con los filtros de la pantalla, los nombra y dice qué cuadro no cambia', () => {
  const x: FiltroPT = { ...SIN_FILTRO_PT, clase: 'C-3' }, id = de(L).id, hs = hojasPT(t, id, ['Filtros: Clase: C-3'], false, tramoInicial(HOY), x), hoja = (n: string) => hs.find((h) => h.nombre === n)!, col = (n: string, q: string) => { const h = hoja(n), i = h.encabezado.indexOf(q); assert.ok(i >= 0, q); return h.filas.map((f) => f[i]); };
  assert.deepEqual(col('Lotes', 'Lote'), ['EP-L4']); assert.deepEqual(col('Clases', 'Clase'), ['C-3']); assert.deepEqual(col('Presentaciones', 'En libros (kg)'), [4000]); assert.deepEqual([...new Set(col('Entregas', 'Pedido'))].sort(), ['PED-EP-4', 'PED-EP-5'], 'el pedido que no dice su clase se queda, marcado'); assert.ok(hs.every((h) => h.titulo!.some((q) => q === 'Filtros: Clase: C-3')));
  assert.match(hoja('Resumen').titulo!.join(' '), /Este cuadro no cambia con el filtro de clase/); assert.doesNotMatch(hoja('Lotes').titulo!.join(' '), /no cambia/);
  for (const ver of ['existencias', 'pedidos', 'proyeccion', 'calidad', 'rotacion'] as const) for (const q of tablasPT(t, ver, id, x)) { const h = hs.find((y) => y.titulo![0] === q.titulo)!; assert.equal(h.filas.length, Math.max(1, q.filas.length), q.id); }
  const naves = hojasPT(t, '', [], false, tramoInicial(HOY), { ...SIN_FILTRO_PT, lugar: 'Nave 2', estado: 'liberado' }).find((h) => h.nombre === 'Lotes')!; assert.deepEqual(naves.filas.map((f) => f[0]), ['EP-HS']);
});
test('Excel: la dirección trae los filtros y uno que no existe no filtra', () => {
  const l = (o: Record<string, string>) => leerFiltroPT((k) => o[k]); assert.deepEqual(l({ clase: 'C-3', presentacion: 'granel', lugar: 'TK-1', calidad: 'liberado' }), { clase: 'C-3', presentacion: 'Granel', lugar: 'TK-1', estado: 'liberado' }); assert.deepEqual(l({ calidad: 'inventado' }), SIN_FILTRO_PT);
  const f = de(H), S = { desde: HOY, hasta: topeDe(HOY, 7), libera: null, acepta: 0 }; assert.equal(proyectar(f, S).requerida, proyectar(f, S, () => true).requerida);
});
test('Sin leer los pedidos ningún cuadro dice que no hay: queda sin dato, también con un filtro puesto', () => {
  const ciega = con({}, { compromisos: null }), ids = (ver: 'pedidos' | 'proyeccion', x = SIN_FILTRO_PT, y = ciega) => tablasPT(y, ver, '', x).filter((q) => ['entregas', 'contratos', 'envasado', 'horizontes', 'escenarios', 'plan', 'abiertos'].includes(q.id) && !q.filas.length);
  for (const x of [SIN_FILTRO_PT, { ...SIN_FILTRO_PT, clase: 'C-3' }]) { const q = [...ids('pedidos', x), ...ids('proyeccion', x)]; assert.ok(q.length >= 5, String(q.length)); for (const y of q) assert.match(y.vacio, /No se pud(o|ieron) leer.*sin dato/, y.id); }
  const q = ids('pedidos', { ...SIN_FILTRO_PT, clase: 'C-3', presentacion: 'Granel' }, t); assert.ok(q.length); for (const y of q) assert.equal(y.vacio, 'Nada con esos filtros.', y.id);
});
