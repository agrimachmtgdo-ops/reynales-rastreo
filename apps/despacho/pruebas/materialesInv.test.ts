/** Materiales y abastecimiento (01.03-B). Los ejemplos de aceptación del diseño y la conciliación con el Resumen. Todas las cantidades son inventadas. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { SUPUESTOS, calcular, type BaseEsc, type Supuestos } from '../src/lib/panel/escenariosInv.ts';
import { materialesMP, resumenInv, seccionesInv } from '../src/lib/panel/inventarios.ts';
import { VER_MAT, leerMaterial, leerVerMat, type MaterialesVista } from '../src/lib/panel/materialesInv.ts';
import { MIN_HISTORIA, desvio, proponerSeguridad, puntoReposicion, repartir, ritmoInsumo } from '../src/lib/panel/reglasInv.ts';
import { diasDe, SIN_FILTRO, csvMat, lotesFiltrados, tablasMat } from '../src/lib/panel/tablasMat.ts';
import { materialesFicticio } from './apoyo/materialesFicticio.ts';
import { mas } from './apoyo/panelFicticio.ts';

const HOY = '2027-03-10', x = materialesFicticio(HOY), d = x.panel(), v = resumenInv(d)!, m = materialesMP(d)!, P = x.P, de = (id: string, y: MaterialesVista = m) => y.filas.find((f) => f.id === id)!;
const base = (y: Partial<BaseEsc> = {}): BaseEsc => ({ hoy: HOY, utilizable: 120000, diario: 18000, dias: 30, aprobado: [], sinPlan: 'No hay ninguna fórmula aprobada y vigente', plan: [], lineas: [], programados: [], seguridad: null, genera: 0, serie: [], pendiente: null, ...y }), sup = (y: Partial<Supuestos> = {}): Supuestos => ({ ...SUPUESTOS, ...y });
const tabla = (ver: Parameters<typeof tablasMat>[1], id: string, t: string, y = m, s = SUPUESTOS) => tablasMat(y, ver, id, SIN_FILTRO, s).find((q) => q.id === t)!;

test('ejemplo 1: 120.000 kg, 18.000 por día, seguridad de 40.000 y 50.000 que llegan el día 5', () => {
  const r = calcular(base(), sup({ seguridad: 40000, ingreso: 50000, ingresoFecha: mas(HOY, 5) }));
  assert.equal(r.con!.p.saldo, -82000); assert.equal(r.con!.p.comprar, 122000, 'lleva cada día al stock de seguridad'); assert.equal(r.sin!.p.saldo, -132000); assert.equal(r.con!.dias.length, 14); assert.equal(r.con!.dias[4]!.entra, 50000);
  const tarde = calcular(base(), sup({ seguridad: 40000, ingreso: 50000, ingresoFecha: mas(HOY, 10) })); assert.equal(tarde.con!.p.faltante, mas(HOY, 7), 'falta antes de que llegue'); assert.equal(tarde.con!.p.saldo, -82000);
  const cero = calcular(base(), sup({ seguridad: 40000 })); assert.deepEqual(cero.sin, cero.con, 'sin ingresos las dos curvas son la misma');
});
test('ejemplo 2: seguridad, agotamiento y faltante son tres fechas distintas', () => {
  const p = calcular(base({ utilizable: 480000, diario: 40000 }), sup({ seguridad: 80000 })).con!.p; assert.deepEqual([p.seguridad, p.agota, p.faltante], [mas(HOY, 10), mas(HOY, 12), mas(HOY, 13)]);
  const corto = calcular(base({ utilizable: 480000, diario: 10000 }), sup()).con!.p; assert.deepEqual([corto.agota, corto.faltante, corto.comprar], [null, null, 0], 'fuera del horizonte no se extiende');
});
test('ejemplo 3: lo pendiente se descuenta una sola vez entre la soya y el extraído', () => {
  const r = repartir(6000, 6000.3, 30000); assert.equal(r.juntos, 30000.3); assert.deepEqual([r.deA, r.a, r.b], [{ min: 0, max: 6000 }, { min: 0.3, max: 6000.3 }, { min: 24000, max: 30000 }]); assert.equal(r.insuficiente, 0);
  const falta = repartir(10000, 3000, 5000); assert.deepEqual([falta.insuficiente, falta.juntos], [2000, 0], 'si no alcanza entre los dos, se dice cuánto'); assert.deepEqual(repartir(6000, 6000.3, 30000, 1000).deA, { min: 0, max: 1000 }, 'respeta el tope conocido');
  const e = de(P.ext), s = de(P.soyaA); assert.deepEqual(e.posterior, { min: 1000, max: 7000 }); assert.deepEqual(s.posterior, { min: 474000, max: 480000 }); assert.equal(m.his!.reparto!.juntos, 481000); assert.ok(e.provisional.includes('Hay consumo sin declarar'));
  const pendiente = (min: number, max: number) => diasDe({ ...s, posterior: { min, max } }).baja!.at(-1), d = s.ritmo!.diario;
  assert.equal(pendiente(d * 9.1, d * 9.9), 'Serían 9 días al declarar lo pendiente'); assert.equal(pendiente(d * 8.5, d * 9.9), 'Entre 8 y 9 al declarar lo pendiente');
  assert.equal(calcular(s.base, sup()).inicial, 474000); assert.equal(calcular(s.base, sup({ reparto: 'min' })).inicial, 480000);
});
test('ejemplo 4: lo retenido no es utilizable y la diferencia física es medido menos libros', () => {
  const f = de(P.expeller); assert.equal(f.kg, 42000); assert.equal(f.restringido, 20000); assert.equal(f.utilizable, 22000, 'la reserva cae sobre lo retenido: no se resta dos veces'); assert.equal(f.comprometido!.enRiesgo, 5000);
  assert.ok(m.asuntos.some((a) => a.material === P.expeller && a.nivel === 1 && /respalde/.test(a.que)));
  const dsc = de(P.desc); assert.equal(dsc.medido.diferencia!.kg, -15); assert.ok(m.asuntos.some((a) => a.material === P.desc && a.nivel === 3 && a.cantidad === -15));
});
test('concilia con el Resumen: mismos kilos, utilizable, ritmo y fechas, sin volver a calcularlos', () => {
  for (const i of v.insumos!) { const f = de(i.id); assert.deepEqual([f.kg, f.restringido, f.utilizable, f.ritmo, f.historico, f.fechas, f.comprometido], [i.kg, i.restringido, i.utilizable, i.ritmo, i.historico, i.fechas, i.comprometido], i.nombre); assert.deepEqual(f.ventanas.find((w) => w.ventana === 30)!.r, i.ritmo); if (i.plan) { const r = calcular({ ...f.base, pendiente: null }, sup({ escenario: 'aprobado', horizonte: 14 })); assert.deepEqual([r.con!.p.faltante, r.con!.p.saldo, r.con!.p.necesidad], [i.plan.faltante, i.plan.saldo, i.plan.necesidad]); } }
  assert.equal(m.total.kg, m.total.conciliado, 'todo lo que no es terminado, una sola vez'); assert.equal(m.total.kg, m.lotes.reduce((s, l) => s + l.f.kg, 0)); assert.ok(m.filas.every((f) => f.grupo !== 'terminado'));
  const h = calcular({ ...de(P.soyaB).base, pendiente: null }, sup({ horizonte: 30 })); assert.equal(h.con!.p.faltante, de(P.soyaB).fechas!.faltante);
});
test('los consumos: ventanas de días completos, días sin registro y uso por línea', () => {
  const f = de(P.soyaB), w = (n: number) => f.ventanas.find((q) => q.ventana === n)!; assert.deepEqual(f.ventanas.map((q) => q.ventana), [7, 15, 30, 60, 90]); assert.equal(w(7).r!.hasta, mas(HOY, -1), 'hoy no entra'); assert.equal(w(7).r!.kg, 6 * 14000); assert.equal(w(7).efectivos, 6); assert.equal(w(7).operativa, 14000); assert.equal(w(7).r!.diario, 12000); assert.equal(w(90).r!.dias, 30, 'divide por los días que el registro cubre');
  const l = de(P.soyaA).lineas[0]!; assert.equal(l.linea, 'Harina integral'); assert.equal(Math.round(l.kgt! * 100) / 100, 909.09); assert.equal(Math.round(l.mezcla! * 100) / 100, 86.96); assert.deepEqual([l.medido, l.estimado], [300000, 600000]); assert.equal(l.estandar, null);
  const b = de(P.soyaB).lineas[0]!; assert.equal(b.porDia, true); assert.equal(Math.round(b.estandar! * 100) / 100, 1020.41); assert.equal(Math.round(desvio(b.kgt, b.estandar)! * 10) / 10, 0, 'mismo alcance arriba y abajo'); assert.equal(desvio(100, null), null); assert.equal(desvio(100, 0), null);
  const u = de(P.soyaA).turnos; assert.deepEqual([u.length, u[0]!.turno, u[0]!.jefe, u[0]!.estado, u[1]!.estado], [30, 'Noche', 'Jefatura de ejemplo', 'Cerrado, por aprobar', 'Aprobado']); assert.equal(de(P.soyaB).turnos[0]!.turno, null, 'la línea que anota por día no se reparte entre turnos');
  const parado = materialesFicticio(HOY).panel({ usos: x.abasto.usos!.filter((c) => c.fecha !== mas(HOY, -3)) }), q = de(P.soyaA, materialesMP(parado)!).ventanas[0]!; assert.equal(q.r!.sinRegistro, 1); assert.equal(q.r!.dias, 7, 'un día sin registro no se borra del calendario');
});
test('una fuente que falla no es cero: se nombra y la cifra queda sin base', () => {
  const y = materialesMP(x.panel({ usos: null, turnos: null, ordenes: null, recepciones: null, arribos: null, his: null, precios: null }, { consumos: null }))!; for (const n of ['Consumos', 'Producción por turno', 'Órdenes de compra', 'Recepciones', 'Arribos programados', 'Precios de compra']) assert.ok(y.sinLeer.includes(n), n);
  const f = de(P.soyaA, y); assert.equal(f.ritmo, null); assert.equal(f.historico.tipo, 'sin-base'); assert.equal(f.kg, 480000, 'los libros sí se leyeron'); assert.match(calcular(f.base, sup()).causa!, /No hay consumos registrados/); assert.match(tabla('compras', '', 'ordenes', y).vacio, /No se pudieron leer/); assert.match(tabla('compras', '', 'recepciones', y).vacio, /No se pudieron leer/);
  const z = materialesMP(x.panel({ ordenes: [] }))!; assert.match(tabla('compras', '', 'ordenes', z).vacio, /Ninguna orden/); assert.ok(!z.sinLeer.length, z.sinLeer.join());
  const viejo = materialesMP({ ...d, almacen: { ...d.almacen!, abasto: null } })!; assert.ok(viejo.sinLeer.includes('Abastecimiento'));
});
test('escenarios: cada uno dice de dónde sale o por qué no se puede', () => {
  const b = base({ plan: [{ linea: 'L', fecha: mas(HOY, 1), kg: 10000 }, { linea: 'L', fecha: mas(HOY, 3), kg: 10000 }], lineas: [{ linea: 'L', kgt: 900, nominal: 2000, factor: 0.5 }] });
  assert.match(calcular(b, sup({ escenario: 'aprobado' })).causa!, /fórmula aprobada/); const plan = calcular(b, sup({ escenario: 'vigente' })); assert.equal(plan.hipotesis, true); assert.deepEqual(plan.con!.dias.map((q) => q.sale), [9000, 0, 9000]); assert.equal(plan.corto, true, 'no sigue más allá del plan'); assert.equal(plan.hasta, mas(HOY, 3));
  assert.equal(calcular(b, sup({ escenario: 'maximo' })).diario, 21600, '2.000 × 0,5 × 24 h × 900 kg/t'); assert.match(calcular(b, sup({ escenario: 'manual' })).causa!, /Escriba/); assert.equal(calcular(b, sup({ escenario: 'manual', manual: 100, epoca: 50 })).diario, 150); assert.match(calcular(base({ lineas: [{ linea: 'L', kgt: 900, nominal: null, factor: null }] }), sup({ escenario: 'maximo' })).causa!, /capacidad/);
  const p = base({ programados: [{ fecha: mas(HOY, 2), kg: 1000 }] }); assert.equal(calcular(p, sup()).entra, 0, 'programado no es confirmado'); assert.equal(calcular(p, sup({ programados: true })).entra, 1000); assert.equal(calcular(p, sup({ ingreso: 500, ingresoFecha: HOY })).entra, 0, 'lo de hoy ya está en libros o no llegó');
  assert.equal(calcular(base(), sup({ genera: 1000 })).con!.p.saldo, -118000);
});
test('fecha límite, punto de pedido y stock de seguridad solo con datos que alcancen', () => {
  const r = calcular(base({ diario: 10000 }), sup({ seguridad: 20000, entrega: 5, control: 2, precio: 500 })); assert.equal(r.con!.p.seguridad, mas(HOY, 10)); assert.equal(r.con!.compra.limite, mas(HOY, 3)); assert.equal(r.punto, 90000); assert.equal(r.fondos, 20000); assert.equal(calcular(base(), sup()).con!.compra.limite, null, 'sin plazo no hay fecha'); assert.equal(calcular(base(), sup()).punto, null);
  assert.ok(calcular(base(), sup({ entrega: 3, control: 0 })).con!.compra.limite! >= HOY); assert.ok(calcular(base({ diario: 60000 }), sup({ entrega: 10 })).con!.compra.tarde > 0, 'aunque se pida hoy, falta');
  assert.equal(proponerSeguridad(Array(MIN_HISTORIA - 1).fill(10), 3, 95), null); assert.equal(proponerSeguridad(Array(40).fill(10), 20, 95), null, 'pide tres plazos completos'); assert.deepEqual(proponerSeguridad(Array(40).fill(10), 5, 95), { kg: 0, plazos: 36 }); assert.ok(proponerSeguridad(Array.from({ length: 60 }, (_, i) => (i % 10 ? 10 : 100)), 3, 95)!.kg > 0); assert.equal(puntoReposicion(100, 7, 50), 750);
});
test('el extraído se genera, se usa y cierra con los libros; no se sugiere comprarlo', () => {
  const h = m.his!; assert.deepEqual([h.generado, h.consumido, h.otros, h.saldo], [6000, 3000, 0, 7000]); assert.equal(h.apertura + h.generado - h.consumido + h.otros, h.saldo); assert.equal(de(P.ext).compra, false); assert.ok(!tabla('abastecimiento', '', 'necesidad').filas.some((f) => f[0]!.material === P.ext || f[0]!.material === P.desc)); assert.match(tabla('conciliacion', P.ext, 'extraido').nota!, /nunca como compra/);
});
test('proveedores, órdenes parciales y arribos: programado no es recibido', () => {
  const s = de(P.soyaA).suministro, p1 = s[0]!, p2 = s[1]!; assert.deepEqual([p1.entregas, p1.kg, p1.parte, p1.aceptacion], [2, 60000, 75, 100], 'participa en lo recibido, aunque después se rechace'); assert.deepEqual([p2.kg, p2.sinPeso, p2.aceptacion, p2.rechazado], [20000, 1, 0, 20000]); assert.deepEqual([p1.dependencia, p2.dependencia], [100, 0], 'depende de lo aceptado'); assert.deepEqual([p1.conPlazo, p1.aTiempo, p1.plazo], [1, 0, null], 'una orden vencida a medias no es entrega completa'); const se = de(P.sesamo).suministro[0]!; assert.deepEqual([se.aTiempo, se.conPlazo, se.plazo, se.aceptacion], [1, 1, 8, null]);
  const o = tabla('compras', '', 'ordenes').filas[0]!; assert.deepEqual([o[4]!.n, o[5]!.n, o[6]!.n, o[7]!.tono], [100, 60, 40, 'alerta']); assert.ok(m.asuntos.some((a) => a.id === 'orden-o1' && a.nivel === 2)); assert.equal(de(P.sesamo).atrasado, 5000); assert.deepEqual(de(P.soyaA).programados.map((q) => q.kg), [90000]);
  assert.deepEqual(m.asuntos.map((a) => a.nivel), [...m.asuntos.map((a) => a.nivel)].sort(), 'uso, compra, diferencias y exceso, en ese orden');
});
test('el costo propio, la referencia y lo no valorado no se mezclan; sin permiso no se muestra', () => {
  const f = tabla('resumen', P.soyaA, 'valor').filas[0]!; assert.match(f[2]!.t!, /Bs 780\.000/); assert.equal(f[4]!.kg, 220000); assert.match(f[3]!.t!, /3\.000 por t/); assert.match(f[5]!.t!, /Bs 1\.440\.000/); const c = tabla('resumen', P.mungo, 'valor').filas[0]!; assert.equal(c[2]!.t, 'Ninguno'); assert.equal(c[4]!.kg, 38000, 'sin costo queda sin valorar, no en cero');
  const sin = materialesMP(x.panel({ precios: null, veCostos: false }, { valor: null }))!; assert.equal(sin.veCostos, false); assert.ok(!tablasMat(sin, 'resumen').some((t) => t.id === 'valor')); assert.ok(!sin.sinLeer.includes('Precios de compra')); assert.doesNotMatch(JSON.stringify(VER_MAT.map((q) => tablasMat(sin, q.id, P.soyaA))), /Bs |USD/);
});
test('Calidad y Conciliación: especificación, resultado, vigencia y diferencia medida', () => {
  const c = tabla('calidad', P.soyaA, 'calidad'), f = c.filas.find((q) => q[0]!.t === 'EJ-A1')!; assert.equal(f[5]!.t, 'Aceptado al recibir'); assert.match(f[6]!.baja![0]!, /Humedad hasta 13 %/); assert.match(f[7]!.t!, /humedad 12,5 %/); assert.equal(f[9]!.t, 'Sin dato'); assert.equal(tabla('calidad', '', 'calidad').filas[0]![2]!.tono, 'alerta', 'primero lo que no está liberado'); const e = tabla('conciliacion', P.desc, 'medicion').filas[0]!; assert.deepEqual([e[2]!.kg, e[3]!.kg, e[4]!.kg], [8000, 7985, -15]);
  const t = materialesMP(x.panel({ usos: x.abasto.usos!.map((q, i) => (i ? q : { ...q, en: `${HOY}T18:00:00Z` })).map((q, i) => (i === 5 ? { ...q, en: `${HOY}T18:00:00Z` } : q)) }))!; assert.equal(t.tardios.length, 1, 'un día después no es tarde');
});
test('un saldo negativo se separa y pide revisión', () => {
  const lotes = [...x.almacen.lotes!, { ...x.de('EJ-SE1'), id: 'neg', codigo: 'EJ-NEG', kg: -120 }], y = materialesMP(x.panel({}, { lotes }))!, f = de(P.sesamo, y); assert.equal(f.kg, 120000); assert.equal(f.negativos, -120); assert.ok(f.provisional.includes('Tiene saldos negativos')); assert.ok(y.asuntos.some((a) => a.id === `negativo-${P.sesamo}` && a.tono === 'alerta'));
});
test('filtros por categoría, uso, proveedor, ubicación y estado; el producto manda', () => {
  assert.equal(lotesFiltrados(m, P.soyaA, SIN_FILTRO).length, 2); assert.deepEqual(lotesFiltrados(m, '', { ...SIN_FILTRO, estado: 'restringido' }).map((l) => l.codigo), ['EJ-EX2']); assert.equal(lotesFiltrados(m, '', { ...SIN_FILTRO, lugar: 'GAL-3' }).length, 2); assert.ok(lotesFiltrados(m, '', { ...SIN_FILTRO, uso: 'Soya para leche' }).every((l) => l.material === P.soyaB)); assert.equal(lotesFiltrados(m, P.soyaB, { ...SIN_FILTRO, lugar: 'GAL-3' }).length, 0);
  assert.equal(leerMaterial('no-existe', m), ''); assert.equal(leerMaterial(P.soyaA, m), P.soyaA); assert.equal(leerVerMat('consumos'), 'consumos'); assert.equal(leerVerMat('x'), 'resumen');
});
test('el CSV dice planta, corte, filtros y unidad, y no deja ejecutar fórmulas', () => {
  const t = csvMat(tablasMat(m, 'existencias', P.soyaA), [['Planta', 'De ejemplo'], ['Producto', '=1+1'], ['Filtros', 'a;b']], true); assert.ok(t.startsWith('\uFEFFPlanta;De ejemplo\r\n')); assert.match(t, /Producto;'=1\+1/); assert.match(t, /Filtros;"a;b"/); assert.match(t, /cantidades;toneladas/); assert.match(t, /;480;/); assert.match(csvMat(tablasMat(m, 'existencias', P.ext), [], false), /;6999,6;/, 'conserva los decimales del registro');
});
test('las ocho vistas se arman con y sin producto, y el Excel y el PDF salen de las mismas tablas', () => {
  for (const f of ['', ...m.filas.map((y) => y.id)]) for (const y of VER_MAT) for (const t of tablasMat(m, y.id, f)) for (const fila of t.filas) assert.equal(fila.length, t.cols.length, `${y.id} ${t.id}`);
  const s = seccionesInv('materiales', d); assert.deepEqual(s.map((q) => q.titulo), ['Decisión por producto', 'Dónde está', 'Consumo registrado', 'Abastecimiento', 'Conciliación y lo que falta registrar']); assert.ok(s.every((q) => q.tablas!.length)); assert.doesNotMatch(JSON.stringify([m, s]), /NaN|undefined|Infinity/);
});
test('con un conteo a ciegas no se arma nada', () => {
  const ciego = { ...d, inventario: { ...d.inventario!, silos: { ...d.inventario!.silos!, silos: null, conteo_abierto: 'x' } } } as typeof d; assert.equal(materialesMP(ciego), null); assert.equal(resumenInv(ciego), null);
});
test('la ventana de 30 días del Resumen no cambia porque Materiales lea más historia', () => {
  const largo = [...x.abasto.usos!, { ...x.abasto.usos![0]!, fecha: mas(HOY, -60), en: `${mas(HOY, -60)}T20:00:00Z` }], y = de(P.soyaA, materialesMP(x.panel({ usos: largo }))!); assert.deepEqual(y.ventanas.find((w) => w.ventana === 30)!.r, ritmoInsumo(x.almacen.consumos!, P.soyaA, HOY)); assert.equal(y.ventanas.at(-1)!.r!.dias, 60);
});
test('la pantalla no guarda, no escribe y no arma direcciones con datos', () => {
  const p = readFileSync(new URL('../src/app/(panel)/inicio/MaterialesInv.tsx', import.meta.url), 'utf8'), s = readFileSync(new URL('../src/lib/panel/abastoServidor.ts', import.meta.url), 'utf8'); assert.doesNotMatch(p, /localStorage|sessionStorage|\.rpc\(|use server|method:/); assert.doesNotMatch(s, /\.(insert|update|delete|upsert)\(/); assert.match(p, /conPermiso\('bajó'/); assert.match(p, /conPermiso\('imprimió'/);
});
