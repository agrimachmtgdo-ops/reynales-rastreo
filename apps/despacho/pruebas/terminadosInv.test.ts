/** Terminados por producto base. Cantidades inventadas: dos productos en sacos de 50 kg y uno de ellos también a granel. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { resumenInv, seccionesInv, terminadosPT } from '../src/lib/panel/inventarios.ts';
import type { DatosInventario } from '../src/lib/panel/inventario.ts';
import { NOMBRE_LINEA } from '../src/lib/panel/resumenInv.ts';
import { leerProducto, tablasProducto, textoLibre, type FaltaPT, type TerminadosVista } from '../src/lib/panel/terminadosInv.ts';
import { resumenFicticio } from './apoyo/resumenFicticio.ts';

const x = resumenFicticio('2027-03-10'), d = x.panel(), v = resumenInv(d)!, t = terminadosPT(d)!, sum = (xs: number[]) => xs.reduce((s, y) => s + y, 0), de = (n: string, y: TerminadosVista = t) => y.filas.find((f) => f.nombre === n)!, H = NOMBRE_LINEA.harina!, L = NOMBRE_LINEA.leche!;
const con = (y: Partial<DatosInventario>) => ({ ...d, inventario: { ...x.inventario, ...y } as DatosInventario }), cs = x.inventario.compromisos!, partes = (f: FaltaPT) => f.calidad + f.comercial + f.firme;

test('dos productos en sacos del mismo peso son dos filas, y lo que está a granel no se junta con los sacos del otro', () => {
  assert.deepEqual(t.filas.map((f) => [f.nombre, f.kg]), [[H, 85000], [L, 90000]]);
  assert.deepEqual(de(H).clases.flatMap((c) => c.presentaciones.map((p) => [c.clase, p.presentacion, p.unidades, p.kg])), [['Única', 'Granel', null, 75000], ['Única', 'Sacos de 50 kg', 200, 10000]]); assert.equal(de(H).conClases, false, 'harina abre directo sus presentaciones');
  assert.ok(de(L).conClases); assert.equal(sum(de(L).clases.flatMap((c) => c.presentaciones.map((p) => p.unidades!))), 1800);
});
test('cada producto concilia con el Resumen y el total no repite subtotales', () => {
  for (const f of t.filas) {
    const p = v.productos.find((q) => q.id === f.id)!, w = v.ventas!.productos.find((q) => q.base === f.id)!; assert.deepEqual([f.kg, f.sinLiberar, f.libre], [p.kg, p.restringido, w.libre], f.nombre); assert.equal(sum(f.clases.map((c) => c.kg)), f.kg); assert.equal(sum(f.clases.map((c) => c.sinLiberar)), f.sinLiberar); assert.equal(sum(f.clases.flatMap((c) => c.presentaciones.map((q) => q.kg))), f.kg); assert.equal(sum(t.fichas.filter((q) => q.base === f.id).map((q) => q.kg)), f.kg);
    const c = f.cuenta!; assert.equal(f.kg - f.sinLiberar - c.granel - c.reserva - c.asignado - c.condicionado, f.libre.min, 'de los libros a lo libre, cada kilo una vez'); assert.equal(partes(f.falta!), f.falta!.total, 'el faltante se reparte sin repetir'); assert.equal(sum(f.clases.map((q) => q.faltante)), f.falta!.total);
  }
  assert.deepEqual([t.total.kg, t.total.sinLiberar, t.total.libre, t.total.falta!.total, t.total.falta!.total - t.total.falta!.calidad], [v.terminado.total, v.terminado.pendiente, v.ventas!.total.libre, v.ventas!.brecha.conLiberado, v.ventas!.brecha.condicionado]);
});
test('un pedido sin clase deja el libre por validar, con rango, causa y responsable', () => {
  const f = de(L); assert.equal(f.validar, true); assert.deepEqual(f.libre, { min: 34000, max: 44000 }); assert.match(f.limites[0]!.que, /no dice la clase: puede tomar hasta 10\.000 kg/); assert.equal(f.limites[0]!.quien, 'Comercial'); assert.match(textoLibre(f), /^Por validar, entre 34\.000 kg y 44\.000 kg$/); assert.equal(f.falta!.posible, 10000); assert.match(f.pasos[0]!.que, /Definir la clase/);
  const h = de(H); assert.deepEqual([h.validar, h.libre.min, h.limites[0]!.quien], [false, 0, 'Producción']); assert.deepEqual([h.falta!.calidad, h.falta!.firme, h.falta!.envasar], [11000, 35000, 64000], 'lo que falta envasar va aparte: ya existe');
  const claro = de(L, terminadosPT(con({ compromisos: cs.filter((c) => c.producto_id !== x.P.leche) }))!); assert.deepEqual([claro.validar, claro.libre], [false, { min: 44000, max: 44000 }], 'sin ese pedido queda confirmado');
});
test('las clases inversas no se mezclan ni se cubren entre sí', () => {
  const c = (n: string) => de(L).clases.find((q) => q.clase === n)!; assert.deepEqual([c('C-1:C-2').kg, c('C-2:C-1').kg, c('C-2:C-1').sinLiberar, c('C-2:C-1').libre.max], [8000, 800, 800, 0]); assert.deepEqual([c('C-3').faltante, c('C-1').faltante], [24800, 0]);
  assert.deepEqual([c('C-1').libre, c('C-3').libre], [{ min: 12000, max: 22000 }, { min: 0, max: 0 }], 'liberado sin reserva no es libre: C-3 está asignado entero');
});
test('si falta una fuente o dos lecturas no coinciden, nada se da por libre', () => {
  const sin = terminadosPT(con({ compromisos: null }))!; assert.deepEqual([de(L, sin).validar, de(L, sin).libre, de(L, sin).falta, sin.total.falta], [true, { min: 0, max: 89200 }, null, null]); assert.match(de(L, sin).limites[0]!.que, /los pedidos/); assert.match(de(L, terminadosPT(con({ existencias: null }))!).limites[0]!.que, /las existencias/);
  const otra = de(L, terminadosPT(con({ existencias: x.inventario.existencias!.map((e) => (e.codigo === 'EJ-L1' ? { ...e, fisico_kg: 41000 } : e)) }))!); assert.equal(otra.libre.min, 0); assert.ok(otra.validar && otra.limites.some((q) => /difieren en 1\.000 kg/.test(q.que)));
  const vencido = { ...d, almacen: { ...x.almacen, lotes: x.almacen.lotes!.map((l) => (l.codigo === 'EJ-L4' ? { ...l, vence: '2027-03-01' } : l)) } }; assert.deepEqual(de(L, terminadosPT(vencido)!).libre, { min: 20000, max: 44000 }, 'lo vencido que las existencias aún ofrecen baja el mínimo');
  const nadie = terminadosPT(con({ compromisos: [...cs, { ...cs[0]!, id: 'n', linea_id: 'n', venta: 'PED-EJ-9', producto_id: null, producto: 'Sin dato', presentacion: null, reservado_kg: 0, por_reservar_kg: 5000, disponible_kg: 0, faltante_kg: 5000, por_liberar_kg: 0, por_producir_kg: 5000 }] as never }))!; assert.equal(nadie.filas.at(-1)!.id, 'sin-producto'); assert.equal(nadie.total.falta!.total, t.total.falta!.total + 5000); assert.equal(de(L, nadie).libre.min, 29000);
});
test('un terminado nuevo del catálogo entra solo, sin tocar el código', () => {
  const y = { ...d, almacen: { ...x.almacen, detalle: { ...x.almacen.detalle!, terminados: [{ id: 'nuevo', nombre: 'Producto nuevo de ejemplo' }, { id: x.P.harina, nombre: 'Harina de catálogo' }] } } }, r = terminadosPT(y)!, f = de('Producto nuevo de ejemplo', r); assert.equal(r.filas.length, 3); assert.deepEqual([f.kg, f.validar, f.pasos, f.limites], [0, false, [], []]); assert.equal(r.total.kg, t.total.kg);
});
test('la barra elige solo productos; los estados quedan dentro del producto y las direcciones de antes siguen sirviendo', () => {
  assert.deepEqual([leerProducto('harina', t, NOMBRE_LINEA), leerProducto(x.P.leche, t, NOMBRE_LINEA), leerProducto('otro', t, NOMBRE_LINEA), leerProducto(undefined, t, NOMBRE_LINEA)], [x.P.harina, x.P.leche, '', '']);
  const lee = (f: string) => readFileSync(new URL(`../src/app/(panel)/inicio/${f}`, import.meta.url), 'utf8'), s = lee('TerminadosInv.tsx'); assert.match(s, /'Todos los productos' \}, \.\.\.elegibles/); assert.doesNotMatch(s, /En sacos|Con saldo sin reserva/); assert.doesNotMatch(lee('page.tsx') + lee('Inventarios.tsx'), /FiltroTerminados|FiltroPT/);
});
test('el Excel y el PDF llevan las mismas filas y su total', () => {
  const [a, b] = tablasProducto(t); assert.equal(a!.filas.length, 3); assert.equal(a!.filas.at(-1)![1]!.v, 175000); assert.equal(sum(b!.filas.map((f) => f[4]!.v as number)), 175000); for (const q of [a!, b!]) for (const f of q.filas) assert.equal(f.length, q.columnas.length);
  assert.deepEqual(seccionesInv('terminados', d)[0]!.tablas!.map((q) => q.id), ['terminados-producto', 'terminados-presentacion', 'terminados']);
});
