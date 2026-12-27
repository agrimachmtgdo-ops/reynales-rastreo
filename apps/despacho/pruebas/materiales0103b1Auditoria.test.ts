/** PR 594, observaciones de la auditoría independiente: dos escenarios, prioridad, proveedores por línea y consumo desconocido. Todas las cantidades son inventadas. */
import assert from 'node:assert/strict';
import test from 'node:test';
import type { DatosAbasto, OrdenAbasto } from '../src/lib/panel/almacen.ts';
import { SUPUESTOS, calcular, dosEscenarios } from '../src/lib/panel/escenariosInv.ts';
import { asuntosInv, materialesMP, resumenInv, seccionesInv, tablasResumen } from '../src/lib/panel/inventarios.ts';
import { VER_MAT, completaEl, type MaterialesVista } from '../src/lib/panel/materialesInv.ts';
import { textoDias, textoFaltante } from '../src/lib/panel/resumenInv.ts';
import { SIN_FILTRO, csvMat, tablasMat } from '../src/lib/panel/tablasMat.ts';
import { materialesFicticio } from './apoyo/materialesFicticio.ts';
import { mas } from './apoyo/panelFicticio.ts';

const HOY = '2027-03-10', x = materialesFicticio(HOY), P = x.P, d = x.panel(), v = resumenInv(d)!, m = materialesMP(d)!, de = (id: string, y: MaterialesVista = m) => y.filas.find((f) => f.id === id)!, precio = (producto_id: string, precio_t: number, tercero_id = 'ter-1', n = 7): NonNullable<DatosAbasto['precios']>[number] => ({ producto_id, tercero_id, precio_t, moneda: 'BOB', tipo: 'aprobado', de: `Compra ${n}`, revisar: null });
const tabla = (ver: Parameters<typeof tablasMat>[1], id: string, t: string, y = m) => tablasMat(y, ver, id, SIN_FILTRO).find((q) => q.id === t)!, celda = (t: ReturnType<typeof tabla>, f: ReturnType<typeof tabla>['filas'][number], c: string) => { const i = t.cols.findIndex((q) => q.t === c); assert.ok(i >= 0, c); return f[i]!; }, fila = (t: ReturnType<typeof tabla>, id: string) => t.filas.find((f) => f[0]!.material === id)!;

test('1 · el ejemplo de la auditoría: 20.000 kg de mínima condicionada y 42.000 kg de contingencia', () => {
  const f = de(P.expeller), e = dosEscenarios(f.base, SUPUESTOS); assert.deepEqual([f.aptitud.confirmado, f.aptitud.porValidar, f.ritmo!.diario], [0, 22000, 3000]); assert.ok(e.difieren);
  assert.deepEqual([e.potencial.r.con!.p.comprar, e.confirmado.r.con!.p.comprar], [20000, 42000]); assert.deepEqual([e.confirmado.r.con!.p.faltante, e.potencial.r.con!.p.faltante], [mas(HOY, 1), mas(HOY, 8)]); assert.equal(calcular(f.base, SUPUESTOS).con!.p.comprar, 42000, 'sin elegir nada, se planifica con lo confirmado');
  const y = materialesMP(x.panel({ precios: [precio(P.expeller, 1000)] }))!, t = tabla('abastecimiento', '', 'necesidad', y), fs = t.filas.filter((q) => q[0]!.material === P.expeller); assert.deepEqual(fs.map((q) => [celda(t, q, 'Escenario').t, celda(t, q, 'Empieza con').kg, celda(t, q, 'Primer faltante').t, celda(t, q, 'Hay que sumar').kg, celda(t, q, 'Capital necesario').t]), [['Confirmado para producir', 0, '11/03/2027', 42000, 'Bs 42.000'], ['Potencial si Calidad libera lo pendiente', 22000, '18/03/2027', 20000, 'Bs 20.000']]);
  const p = tabla('resumen', '', 'decision', y), q = fila(p, P.expeller), n = celda(p, q, 'Necesidad neta a 14 días'); assert.equal(n.kg, 20000); assert.match(n.baja![0]!, /^Necesidad mínima condicionada, si Calidad libera los 22\.000 kg/); assert.match(n.baja![1]!, /^Necesidad de contingencia.*42\.000 kg$/);
  assert.equal(celda(p, q, 'Cobertura').t, '0 días'); assert.equal(celda(p, q, 'Cobertura').baja![1], 'Si Calidad libera lo pendiente: 7 días'); assert.equal(celda(p, q, 'Primer faltante').baja![1], 'Si Calidad libera lo pendiente: 18/03/2027'); assert.deepEqual([celda(p, q, 'Capital requerido').t, celda(p, q, 'Capital requerido').baja![1]], ['Bs 20.000', 'Para la de contingencia: Bs 42.000']);
  assert.equal(celda(p, q, 'Pedir hasta').t, 'Primero, la decisión de Calidad'); assert.match(t.nota!, /La diferencia no es una compra: primero va la decisión/);
});
test('1 · sin nada por decidir hay un solo escenario, y lo confirmado no baja de cero por un consumo sin declarar', () => {
  const a = de(P.soyaA), e = dosEscenarios(a.base, SUPUESTOS); assert.equal(e.difieren, false); assert.deepEqual(e.confirmado.r, e.potencial.r); assert.equal(tabla('abastecimiento', P.soyaA, 'necesidad').filas.length, 1);
  const b = { ...a.base, utilizable: 10000, confirmado: 2000, pendiente: { min: 0, max: 6000 } }, z = dosEscenarios(b, SUPUESTOS); assert.deepEqual([z.confirmado.r.inicial, z.potencial.r.inicial], [0, 4000]);
  const largo = dosEscenarios(de(P.soyaB).base, SUPUESTOS); assert.ok(largo.confirmado.alto!.con!.p.comprar > largo.confirmado.r.con!.p.comprar, 'el rango por días sin registro sigue en cada escenario');
  for (const i of v.insumos!) { const f = de(i.id); assert.deepEqual([f.firme, f.aptitud], [i.firme, i.aptitud], 'el Resumen usa las mismas cuentas'); if (f.firme && f.historico.tipo === 'dias') assert.equal(f.firme.fechas!.faltante, dosEscenarios(f.base, SUPUESTOS).confirmado.r.con!.p.faltante); }
});
test('1 · si no se pudo leer Calidad, lo confirmado es una incógnita y no un cero', () => {
  for (const y of [x.panel({}, { detalle: { ...x.almacen.detalle!, decisiones: null } }), x.panel({}, { detalle: { ...x.almacen.detalle!, lineas: null } })]) { const q = materialesMP(y)!, f = de(P.sesamo, q); assert.equal(f.aptitud.comprobado, false); assert.equal(f.firme, null); assert.equal(f.base.confirmado, null); assert.ok(!q.asuntos.some((a) => a.id.startsWith('riesgo-'))); const t = tabla('resumen', '', 'decision', q); assert.match(celda(t, fila(t, P.sesamo), 'Cobertura').baja![0]!, /no se pudo comprobar/); assert.equal(celda(t, fila(t, P.sesamo), 'Cobertura').tono, 'atencion'); }
});
test('2 · con cero confirmado el riesgo es inmediato y va primero, por mucho saldo contable que haya', () => {
  const s = de(P.sesamo); assert.equal(s.kg, 120000); assert.equal(textoDias(s), '80 días'); assert.deepEqual(m.asuntos.slice(0, 2).map((a) => a.id).sort(), [`riesgo-${P.expeller}`, `riesgo-${P.sesamo}`].sort());
  const a = m.asuntos.find((q) => q.id === `riesgo-${P.sesamo}`)!; assert.deepEqual([a.nivel, a.tono, a.responsable, a.cantidad], [1, 'alerta', 'Calidad', 0]); assert.match(a.que, /^Riesgo inmediato: 0 kg confirmados/); assert.match(a.plazo, /11\/03\/2027/); assert.match(s.accion.que, /^Riesgo inmediato/); assert.ok(!m.asuntos.some((q) => q.id === `validar-${P.sesamo}`), 'un solo asunto por la misma causa');
  assert.ok(m.asuntos.some((q) => q.id === `uso-${P.expeller}` && /^Si Calidad libera lo pendiente, alcanza 7 días/.test(q.que)));
  const t = tabla('resumen', '', 'decision'), f = fila(t, P.sesamo), todo = JSON.stringify(f); assert.doesNotMatch(todo, /Nada que (comprar|pedir)/); assert.match(celda(t, f, 'Pedir hasta').baja![0]!, /^Sin compra solo si Calidad libera los 120\.000 kg pendientes$/); assert.match(celda(t, f, 'Capital requerido').baja![0]!, /^Sin compra solo si Calidad libera/);
  const con = tabla('resumen', '', 'decision', materialesMP(x.panel({ precios: [precio(P.sesamo, 2000)] }))!), c = celda(con, fila(con, P.sesamo), 'Capital requerido'); assert.deepEqual([c.t, c.baja![1]], ['Depende de Calidad', 'Para la de contingencia: Bs 42.000']);
  const as = asuntosInv(d, (z) => z, v).filter((q) => q.id === `material-${P.sesamo}`); assert.equal(as.length, 1, 'también en el Resumen'); assert.equal(as[0]!.nivel, 1); assert.match(as[0]!.dato, /0 días con lo confirmado/); assert.match(JSON.stringify(tablasResumen(v)), /Con lo confirmado para producir: 0 días\. Si Calidad libera lo pendiente: 80 días/);
});
test('3 · cada línea se cumple con sus propias entregas, aunque otra línea de la orden llegue después', () => {
  assert.equal(completaEl(100, [{ fecha: '2027-03-05', cantidad: 60 }, { fecha: '2027-03-01', cantidad: 40 }]), '2027-03-05'); assert.equal(completaEl(100, [{ fecha: '2027-03-01', cantidad: 60 }]), null); assert.equal(completaEl(50, [{ fecha: '2027-03-01', cantidad: 50 }, { fecha: '2027-03-09', cantidad: 5 }]), '2027-03-01', 'lo que llega de más no la atrasa');
  const rs = x.abasto.recepciones!, base = rs[0]!, r = (id: string, producto_id: string, n: number, y = {}) => ({ ...base, id, producto_id, lote_id: null, fecha: `${mas(HOY, -n)}T14:00:00Z`, decidida: `${mas(HOY, -n)}T15:00:00Z`, neto: 10000, ...y });
  const orden: OrdenAbasto = { id: 'o5', numero: 'OC-EJ-5', proveedor: 'Proveedor de ejemplo 1', tercero_id: 'ter-1', categoria: 'soya', fecha: mas(HOY, -21), espera: mas(HOY, -12), estado: 'cerrada', aprobada: `${mas(HOY, -20)}T15:00:00Z`, moneda: 'USD', lineas: [
    { texto: 'Soya', unidad: 't', pedido: 10, recibido: 10, precio: 400, entregas: [{ fecha: mas(HOY, -15), cantidad: 10, recepcion: 'k1' }], productos: [P.soyaB] },
    { texto: 'Expeller', unidad: 'kg', pedido: 10000, recibido: 10000, precio: 0.3, entregas: [{ fecha: mas(HOY, -4), cantidad: 10000, recepcion: 'k2' }], productos: [P.expeller] } ] };
  const y = materialesMP(x.panel({ ordenes: [orden], precios: [], recepciones: [r('k1', P.soyaB, 15, { decidida: `${mas(HOY, -13)}T15:00:00Z` }), r('k2', P.expeller, 4, { decision: null, decidida: null })] }))!, b = de(P.soyaB, y).suministro[0]!, e = de(P.expeller, y).suministro[0]!;
  assert.deepEqual([b.conPlazo, b.aTiempo, b.plazo, b.plazoUso, b.espera.dias], [1, 1, 5, 7, 2], 'recibida en 5 días y usable en 7: a tiempo'); assert.deepEqual([e.conPlazo, e.aTiempo, e.plazo, e.plazoUso, e.completas, e.disponibles, e.espera.pendientes], [1, 0, 16, null, 1, 0, 1], 'llegó, pero Calidad todavía no la dejó usar');
  assert.deepEqual([b.precio, e.precio], [{ precio_t: 400, moneda: 'USD', de: 'Orden OC-EJ-5' }, { precio_t: 300, moneda: 'USD', de: 'Orden OC-EJ-5' }]); const t = tabla('compras', '', 'proveedores', y); assert.equal(celda(t, fila(t, P.expeller), 'Plazo hasta poder usarlo').t, 'Espera a Calidad');
});
test('3 · la disponibilidad sigue la última decisión de Calidad sobre el lote', () => {
  const l = x.de('EJ-A1'), r = { ...x.abasto.recepciones![0]!, fecha: `${mas(HOY, -6)}T14:00:00Z`, decidida: `${mas(HOY, -6)}T15:00:00Z`, lote_id: l.id }, con = (dictamen: { estado: string; en: string } | null | undefined, lotes = x.almacen.lotes!) => de(P.soyaA, materialesMP(x.panel({ recepciones: [{ ...r, dictamen }] }, { lotes }))!).suministro[0]!, en = `${mas(HOY, -2)}T15:00:00Z`;
  assert.deepEqual(con({ estado: 'liberado', en }).espera, { dias: 4, entregas: 1, pendientes: 0 }); assert.deepEqual(con({ estado: 'retenido', en }).espera, { dias: null, entregas: 0, pendientes: 1 }, 'aceptada al llegar y retenida después: no se puede usar'); assert.deepEqual(con(null).espera, { dias: 0, entregas: 1, pendientes: 0 }, 'sin otra decisión vale la aceptación al recibir');
  assert.deepEqual(con({ estado: 'liberado', en }, x.almacen.lotes!.filter((q) => q.id !== l.id)).espera, { dias: 4, entregas: 1, pendientes: 0 }, 'un lote ya consumido también cuenta'); assert.deepEqual([con(undefined).leido, con(undefined).espera], [false, { dias: null, entregas: 0, pendientes: 0 }], 'sin leer Calidad no se dice que espera');
});
test('3 · precio propio con respaldo; si no, el del material va dicho como referencia general', () => {
  const t = tabla('compras', P.soyaA, 'proveedores'), c = (n: number) => t.filas.find((f) => f[1]!.t!.endsWith(` ${n}`))!.at(-1)!; assert.deepEqual([c(1).t, c(1).baja], ['Bs 3.000 por t', ['Compra 1']]); assert.equal(c(2).t, 'Sin precio propio'); assert.equal(c(2).baja![0], 'Referencia general del material: Bs 3.000 por t, Compra 1');
  assert.equal(de(P.soyaA, materialesMP(x.panel({ veCostos: false, precios: null }, { valor: null }))!).suministro[0]!.precio, null); const u = tabla('compras', P.sesamo, 'proveedores', materialesMP(x.panel({ ordenes: [] }))!); assert.equal(u.filas[0]!.at(-1)!.t, 'Sin precio cargado');
});
test('4 · con días sin registro no se afirma que no hubo consumo', () => {
  const f = de(P.mungo), todo = VER_MAT.flatMap((y) => ['', P.mungo, P.ext, P.desc].map((id) => csvMat(tablasMat(m, y.id, id), [], false))).join('\n') + JSON.stringify([tablasResumen(v), seccionesInv('materiales', d)]); assert.equal(f.ritmo!.inciertos, 4);
  assert.doesNotMatch(todo, /[Nn]o tuvo consumo|Sin uso anotado en|Sin consumo(?! registrado)|sin consumo(?! registrado)/); const t = tabla('resumen', '', 'decision'), w = tabla('consumos', '', 'ventanas'); for (const c of [celda(t, fila(t, P.mungo), 'Consumo por día'), celda(t, fila(t, P.mungo), 'Cobertura'), celda(w, fila(w, P.mungo), 'Consumo neto')]) assert.deepEqual([c.t, c.baja], ['Sin consumo registrado', ['4 días pendientes de comprobación']]);
  assert.match(calcular(f.base, SUPUESTOS).causa!, /^Sin consumo registrado en los últimos 30 días; 4 días pendientes de comprobación$/); assert.equal(textoFaltante(f), 'Sin base');
  const cerrado = materialesMP(x.panel({}, { paradas: Array.from({ length: 30 }, (_, k) => ({ fecha: mas(HOY, -k - 1), linea_id: null })) }))!, q = tabla('consumos', '', 'ventanas', cerrado); assert.equal(celda(q, fila(q, P.mungo), 'Consumo neto').kg, 0, 'con los días comprobados, cero es un dato');
});
