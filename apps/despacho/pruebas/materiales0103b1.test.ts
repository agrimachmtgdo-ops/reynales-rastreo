/** Corrección 01.03-B.1 de Materiales: las observaciones de la auditoría, una por una. Todas las cantidades son inventadas. */
import assert from 'node:assert/strict';
import test from 'node:test';
import { SUPUESTOS, calcular, calcularPrudente } from '../src/lib/panel/escenariosInv.ts';
import { asuntosInv, materialesMP, resumenInv, seccionesInv, tablasResumen } from '../src/lib/panel/inventarios.ts';
import { VER_MAT, type MaterialesVista } from '../src/lib/panel/materialesInv.ts';
import { ritmoInsumo, type Parada } from '../src/lib/panel/reglasInv.ts';
import { aptitudDe, diasConfirmados, diasSeguros, textoDias, textoFaltante } from '../src/lib/panel/resumenInv.ts';
import { SIN_FILTRO, csvMat, tablasMat } from '../src/lib/panel/tablasMat.ts';
import { materialesFicticio } from './apoyo/materialesFicticio.ts';
import { mas } from './apoyo/panelFicticio.ts';

const HOY = '2027-03-10', x = materialesFicticio(HOY), d = x.panel(), v = resumenInv(d)!, m = materialesMP(d)!, P = x.P, de = (id: string, y: MaterialesVista = m) => y.filas.find((f) => f.id === id)!;
const tabla = (ver: Parameters<typeof tablasMat>[1], id: string, t: string, y = m) => tablasMat(y, ver, id, SIN_FILTRO).find((q) => q.id === t)!, col = (t: ReturnType<typeof tabla>, nombre: string) => { const i = t.cols.findIndex((c) => c.t === nombre); assert.ok(i >= 0, nombre); return i; }, fila = (t: ReturnType<typeof tabla>, id: string) => t.filas.find((f) => f[0]!.material === id)!;

test('1 · lo que genera la planta no se compra: ni precio, ni capital, ni fecha, ni acceso a Compras', () => {
  for (const id of [P.ext, P.desc]) {
    const f = de(id); assert.equal(f.compra, false); assert.equal(f.precio, null);
    const todo = VER_MAT.flatMap((y) => tablasMat(m, y.id, id)); assert.ok(!todo.some((t) => t.enlace?.href.includes('compras')), 'sin acceso a Compras'); assert.ok(!todo.some((t) => ['necesidad', 'escenarios', 'flujo', 'ordenes', 'arribos', 'proveedores', 'sin-clasificar'].includes(t.id)));
    const t = tabla('resumen', id, 'decision'), y = fila(t, id); assert.equal(y[col(t, 'Arribos confirmados')]!.t, 'No se compra'); for (const c of ['Necesidad neta a 14 días', 'Pedir hasta', 'Capital requerido']) assert.equal(y[col(t, c)]!.t, 'No aplica', c); assert.doesNotMatch(f.accion.que, /compr|pedir|entrega/i); assert.ok(!m.asuntos.some((a) => a.material === id && a.responsable.includes('Compras')));
    const w = tabla('resumen', id, 'valor'); assert.equal(fila(w, id)[col(w, 'Costo de reposición')]!.t, 'No aplica');
  }
  const t = tabla('abastecimiento', '', 'internos'), e = fila(t, P.ext), n = (c: string) => e[col(t, c)]!; assert.deepEqual(t.filas.map((f) => f[0]!.material).sort(), [P.ext, P.desc].sort());
  assert.deepEqual([n('Generado').kg, n('Generado por día').kg, n('Consumido').kg, n('Consumido por día').kg, n('Déficit por día').kg], [6000, 200, de(P.ext).ritmo!.kg, Math.round(de(P.ext).ritmo!.diario * 10) / 10, Math.round(Math.max(0, de(P.ext).ritmo!.diario - 200) * 10) / 10]); assert.equal(n('Sustitución autorizada').t, 'Ninguna registrada');
  assert.equal(fila(t, P.desc)[col(t, 'Generado')]!.kg, 270, 'neto de anulaciones');
  const con = materialesMP(x.panel({}, { detalle: { ...x.almacen.detalle!, plan: { formulas: [{ linea_id: x.H, producto_id: P.harina, partes: [{ producto_id: P.ext, pct: 4 }, { producto_id: P.soyaA, pct: 96 }] }], dias: [] } } }))!; assert.match(fila(tabla('abastecimiento', '', 'internos', con), P.ext).at(-1)!.t!, /Harina integral: 4 %/);
  const sin = materialesMP(x.panel({ internos: null, his: null }))!; assert.equal(de(P.desc, sin).interna, null); assert.equal(fila(tabla('abastecimiento', '', 'internos', sin), P.desc)[col(t, 'Generado')]!.kg, null, 'una lectura fallida no es cero');
});
test('2 · libros, liberación y aptitud son tres cosas: sin uso o sin dictamen queda por validar', () => {
  const a = de(P.soyaA).aptitud, s = de(P.sesamo).aptitud, e = de(P.ext).aptitud; assert.deepEqual([a.porValidar, a.motivos], [0, []]); assert.equal(a.confirmado, de(P.soyaA).utilizable); assert.equal(s.confirmado, 0); assert.equal(s.porValidar, de(P.sesamo).utilizable); assert.equal(s.motivos[0]!.que, 'Recibido sin dictamen'); assert.ok(e.porValidar > 0);
  for (const f of m.filas) assert.equal(Math.round((f.aptitud.confirmado + f.aptitud.porValidar) * 1000), Math.round(Math.max(0, f.utilizable) * 1000), `${f.nombre}: lo utilizable se reparte entero`);
  const lote = x.almacen.lotes!.filter((l) => l.producto_id === P.soyaA), kg = lote.reduce((t, l) => t + l.kg, 0), nada = { total: 0, reservado: 0, asignado: 0, enRiesgo: 0 } as unknown as Parameters<typeof aptitudDe>[3]; assert.equal(aptitudDe(lote, [], kg, nada, d).confirmado, 0, 'sin uso autorizado no se confirma'); assert.equal(aptitudDe(lote, ['Harina integral'], kg, nada, d).confirmado, kg); assert.equal(aptitudDe(lote, ['Harina integral'], kg, null, d).confirmado, 0, 'sin leer lo comprometido no se confirma');
  const detalle = { ...x.almacen.detalle!, recepciones: null }, y = materialesMP(x.panel({}, { detalle }))!; assert.equal(de(P.soyaA, y).aptitud.confirmado, 0); assert.match(de(P.soyaA, y).aptitud.motivos[0]!.que, /No se pudo leer/);
  const automatico = { ...x.almacen.detalle!, recepciones: new Map(), decisiones: new Map(lote.map((l) => [l.id, { estado: 'liberado', en: `${HOY}T10:00:00Z`, quien: null, motivo: null, automatico: true }])) }; assert.equal(de(P.soyaA, materialesMP(x.panel({}, { detalle: automatico }))!).aptitud.confirmado, 0, 'un estado puesto solo no es un dictamen');
  const t = tabla('existencias', '', 'saldos'); for (const c of ['En libros', 'Restringido por Calidad', 'Utilizable según libros', 'Confirmado para producir', 'Por validar', 'Qué falta']) col(t, c);
  const w = tabla('resumen', '', 'decision'), dias = (id: string) => fila(w, id)[col(w, 'Cobertura')]!; assert.equal(diasConfirmados(de(P.sesamo)), 0); assert.equal(dias(P.sesamo).tono, 'atencion', 'lo que falta validar no se da por bueno'); assert.equal(dias(P.sesamo).baja![0], 'Solo con lo confirmado para producir: 0 días'); assert.equal(diasConfirmados(de(P.soyaA)), null); assert.equal(fila(w, P.mungo)[col(w, 'Consumo por día')]!.t, 'Sin uso anotado', 'con días sin registro no se afirma cero');
  for (const i of v.insumos!) assert.deepEqual(de(i.id).aptitud, i.aptitud, 'la misma en el Resumen');
});
test('3 · calendario, válidos, sin registro y con uso: lo desconocido no es cero', () => {
  const cs = (fs: number[], producto_id: string, linea_id: string) => fs.map((n) => ({ producto_id, linea_id, fecha: mas(HOY, -n), kg: 1000 })), parada: Parada[] = [{ fecha: mas(HOY, -4), linea_id: null }];
  // La línea L usó A los días 1, 2 y 10, y solo B el día 3; el 4 fue feriado; del 5 al 9 no hay nada de L, aunque otra línea trabajó.
  const xs = [...cs([1, 2, 10], 'A', 'L'), ...cs([3], 'B', 'L'), ...cs([5, 6, 7, 8, 9], 'C', 'M')], r = ritmoInsumo(xs, 'A', HOY, 30, parada)!; assert.deepEqual([r.dias, r.efectivos, r.paradas, r.validos, r.inciertos], [10, 3, 1, 5, 5]); assert.equal(r.diario, 300); assert.equal(r.prudente, 600);
  assert.equal(ritmoInsumo(xs, 'A', HOY, 30)!.inciertos, 6, 'sin leer la parada, ese día tampoco se sabe'); assert.equal(ritmoInsumo(xs, 'A', HOY, 30, [{ fecha: mas(HOY, -5), linea_id: 'M' }])!.inciertos, 6, 'la parada de otra línea no lo aclara'); assert.equal(ritmoInsumo([...cs([1], 'A', 'L'), { producto_id: 'A', linea_id: 'L', fecha: mas(HOY, -2), kg: 500 }, { producto_id: 'A', linea_id: 'L', fecha: mas(HOY, -2), kg: -500 }], 'A', HOY)!.inciertos, 1, 'lo anotado y anulado no prueba que no hubo consumo');
  const f = de(P.soyaB), i = v.insumos!.find((q) => q.id === P.soyaB)!; assert.ok(f.ritmo!.inciertos > 0); assert.deepEqual([f.historico, f.prudente, f.ritmo], [i.historico, i.prudente, i.ritmo], 'el mismo rango que el Resumen'); assert.ok(f.prudente!.dias < (f.historico as { dias: number }).dias); assert.match(textoDias(f), /^Entre \d+ y \d+ días$/); assert.match(textoFaltante(f), /^Entre el .* y el /); assert.equal(diasSeguros(f), Math.floor(f.prudente!.dias));
  const a = calcular(f.base, { ...SUPUESTOS, horizonte: 30 }).con!.p.comprar, b = calcularPrudente(f.base, { ...SUPUESTOS, horizonte: 30 })!.con!.p.comprar; assert.ok(b > a, 'la reposición también cambia'); assert.equal(calcularPrudente(f.base, { ...SUPUESTOS, escenario: 'manual', manual: 10 }), null);
  assert.match(fila(tabla('consumos', '', 'impacto'), P.soyaB)[5]!.t!, /kg$/); const t = tabla('consumos', '', 'ventanas'), w = fila(t, P.soyaB); assert.equal(w[col(t, 'Días válidos')]!.n! + w[col(t, 'Días sin registro')]!.n!, w[col(t, 'Días calendario')]!.n);
  const firme = materialesMP(x.panel({}, { paradas: Array.from({ length: 30 }, (_, k) => ({ fecha: mas(HOY, -k - 1), linea_id: null })) }))!; assert.equal(de(P.soyaB, firme).prudente, null, 'con las paradas declaradas no queda rango'); assert.equal(de(P.soyaB, firme).ritmo!.diario, f.ritmo!.diario);
  assert.ok(JSON.stringify([asuntosInv(d, (z) => z, v), tablasResumen(v)]).includes(textoDias(f).slice(1)), 'el Resumen dice el mismo rango');
});
test('4 · participación sobre lo recibido, dependencia solo sobre lo aceptado', () => {
  const s = de(P.sesamo).suministro[0]!; assert.deepEqual([s.kg, s.parte, s.aceptado, s.sinDictamen, s.aceptacion, s.dependencia], [20000, 100, 0, 20000, null, null], 'sin dictamen no hay aceptación ni dependencia');
  const base = x.abasto.recepciones!, y = materialesMP(x.panel({ recepciones: [...base, { ...base[0]!, id: 'r90', proveedor_id: 'p9', proveedor: 'Proveedor de ejemplo 9', neto: 20000, decision: null, lote_id: null }, { ...base[0]!, id: 'r91', proveedor_id: 'p8', proveedor: 'Proveedor de ejemplo 8', neto: 20000, decision: 'condicion', lote_id: null }] }))!, q = (n: number) => de(P.soyaA, y).suministro.find((p) => p.proveedor.endsWith(` ${n}`))!; assert.deepEqual([q(1).parte, q(9).parte], [50, (20000 / 120000) * 100]); assert.deepEqual([q(1).dependencia, q(8).dependencia, q(9).dependencia, q(9).aceptacion], [75, 25, 0, null]);
});
test('5 · una orden es de un producto solo si una recepción de planta la enlaza', () => {
  const o1 = x.abasto.ordenes![0]!, sin = { ...o1, id: 'o9', numero: 'OC-EJ-9', lineas: [{ texto: 'Soya a granel', unidad: 't', pedido: 50, recibido: 0, productos: [] as string[] }] }, dos = { ...sin, id: 'o8', numero: 'OC-EJ-8', lineas: [{ ...sin.lineas[0]!, productos: [P.soyaA, P.soyaB] }] }, y = materialesMP(x.panel({ ordenes: [...x.abasto.ordenes!, sin, dos] }))!;
  assert.deepEqual(tabla('compras', P.soyaA, 'ordenes', y).filas.map((f) => f[1]!.t), ['OC-EJ-1'], 'el mismo proveedor no alcanza'); assert.match(tabla('compras', P.soyaA, 'ordenes', y).nota!, /2 líneas de orden sin clasificar/); assert.deepEqual(tabla('compras', '', 'sin-clasificar', y).filas.map((f) => [f[0]!.t, f.at(-1)!.t]), [['OC-EJ-9', 'Sin recepción de planta enlazada'], ['OC-EJ-8', `Recibió productos distintos: ${de(P.soyaA).nombre}, ${de(P.soyaB).nombre}`]]);
  assert.equal(de(P.soyaA, y).suministro[0]!.conPlazo, 1, 'la puntualidad usa solo las enlazadas'); const a = y.asuntos.find((q) => q.id === 'orden-o9')!; assert.equal(a.material, ''); assert.match(a.producto, /^Sin clasificar/); assert.equal(y.asuntos.find((q) => q.id === 'orden-o1')!.material, P.soyaA);
});
test('6 · lo consumido sin producción sale de los kg por tonelada, la mezcla y el desvío, y se lista', () => {
  const antes = de(P.soyaA).lineas[0]!; assert.equal(antes.aparte, 0); assert.equal(m.excepciones.length, 0);
  const vacio = `tH-${mas(HOY, -2)}`, y = materialesMP(x.panel({ turnos: x.abasto.turnos!.map((t) => (t.id === vacio ? { ...t, producido: 0 } : t)) }))!, l = de(P.soyaA, y).lineas[0]!; assert.equal(Math.round(l.kgt! * 1000), Math.round(antes.kgt! * 1000), 'el indicador no se mueve'); assert.equal(l.kg, antes.kg, 'el consumo total sí lo cuenta'); assert.ok(l.aparte > 0); assert.equal(l.sinProduccion, 1); assert.ok(l.kgtTodo! > l.kgt!);
  const e = y.excepciones.filter((q) => q.material === P.soyaA); assert.equal(e.length, 1); assert.equal(e[0]!.kg, l.aparte); assert.equal(e[0]!.causa, 'Sin producción anotada'); assert.equal(de(P.soyaA, y).turnos.find((u) => u.fecha === mas(HOY, -2))!.mezcla, null); assert.match(tabla('consumos', P.soyaA, 'lineas', y).filas[0]![5]!.baja![0]!, /Con lo apartado daría/); assert.deepEqual(de(P.soyaA, y).ritmo, de(P.soyaA).ritmo, 'la cobertura no cambia');
  const nada = materialesMP(x.panel({ turnos: null }))!; assert.equal(nada.excepciones.length, 0); assert.match(tabla('consumos', '', 'excepciones', nada).vacio, /No se pudo leer/);
});
test('7 · la tabla principal trae los once datos de cada producto', () => {
  const t = tabla('resumen', '', 'decision'); assert.deepEqual(t.cols.map((c) => c.t), ['Producto', 'En libros', 'Restringido', 'Utilizable según libros', 'Consumo por día', 'Cobertura', 'Primer faltante', 'Arribos confirmados', 'Necesidad neta a 14 días', 'Pedir hasta', 'Capital requerido', 'Responsable y acción']); assert.equal(t.filas.length, m.filas.length);
  const f = fila(t, P.soyaA); assert.equal(f[col(t, 'Arribos confirmados')]!.t, 'Sin confirmación registrada'); assert.match(f[col(t, 'Arribos confirmados')]!.baja![0]!, /90\.000 kg/); assert.ok(m.filas.filter((q) => q.compra).every((q) => fila(t, q.id).every((c) => c.t !== '')));
  const corta = materialesMP(x.panel({}, { lotes: x.almacen.lotes!.map((l) => (l.producto_id === P.soyaA ? { ...l, kg: l.kg / 10 } : l)) }))!, w = tabla('resumen', '', 'decision', corta), c = fila(w, P.soyaA); assert.ok(c[col(w, 'Necesidad neta a 14 días')]!.kg! > 0); assert.equal(c[col(w, 'Pedir hasta')]!.t, 'Falta el plazo de entrega'); assert.match(c[col(w, 'Capital requerido')]!.t!, /^Bs /);
  const ciego = materialesMP(x.panel({ precios: null, veCostos: false }, { valor: null }))!; assert.ok(tabla('resumen', '', 'decision', ciego).filas.every((q) => ['Sin acceso a costos', 'No aplica', 'Sin base'].includes(q[10]!.t!)));
});
test('8 · dinero inmovilizado por antigüedad, y la masa que falta valorar', () => {
  const t = tabla('resumen', P.soyaA, 'antiguedad'), f = t.filas[0]!; assert.match(f[5]!.t!, /Bs 780\.000/); assert.equal(f[6]!.kg, 220000); assert.ok(f.slice(1, 5).some((c) => /^Bs /.test(c.t ?? ''))); const g = tabla('resumen', P.mungo, 'antiguedad').filas[0]!; assert.equal(g[5]!.t, 'Ninguno'); assert.ok(g.slice(1, 5).every((c) => c.t === 'Sin saldo' || c.t === 'Pendiente de valorar')); assert.equal(g[6]!.kg, de(P.mungo).kg);
  for (const q of m.filas) assert.equal(Math.round(q.edades.reduce((s, e) => s + e.pendiente, 0) * 1000), Math.round((q.valor?.pendiente ?? q.kg) * 1000), q.nombre);
});
test('9 · siguen las ocho vistas, y ninguna salida inventa una cifra', () => {
  assert.equal(VER_MAT.length, 8); for (const f of ['', ...m.filas.map((y) => y.id)]) for (const y of VER_MAT) { const ts = tablasMat(m, y.id, f); assert.ok(ts.length, `${y.id} ${f}`); for (const t of ts) for (const q of t.filas) assert.equal(q.length, t.cols.length, `${y.id} ${t.id}`); assert.doesNotMatch(csvMat(ts, [], false), /NaN|undefined|Infinity|null/); }
  assert.doesNotMatch(JSON.stringify(seccionesInv('materiales', d)), /NaN|undefined|Infinity/);
});
