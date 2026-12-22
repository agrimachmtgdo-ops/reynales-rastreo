import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisos, enCurso, filtrarCiclos, pendientes, type Ciclo } from '../src/lib/ciclo.ts';
import { claveFactura, compararFacturas, leerRegistro, totalesFacturacion, type FilaFactura } from '../src/lib/facturacion.ts';
import { completas, todasLasFilas } from '../src/lib/paginar.ts';
import { register } from 'node:module';

register('./cargadorTsx.mjs', import.meta.url);
const { calcularPedido } = await import('../src/lib/cartera.ts');

const dinero = (v: number, m: string) => `${m} ${v}`;
const base: Ciclo = { id: '1', codigo: 'PED-1', tercero_id: 't', cliente: 'Cliente de prueba', producto: 'Harina', estado: 'en_ejecucion', cerrado: false, entrega_hasta: '2027-01-31', pedido_kg: 100000, programado_kg: 60000,
  despachado_kg: 60000, estimado_kg: 0, entregado_kg: 55000, aceptado_kg: 55000, sin_constancia_kg: 0, faltante_kg: 0, facturado_kg: 30000, por_facturar_kg: 30000, entregado_sin_factura_kg: 0, venta_id: 'v', venta_numero: 7,
  venta_estado: 'aprobada', venta_tipo: 'exportacion', moneda: 'USD', precio_t: 500, compromiso: 50000, facturado: 15000, cobrado: 4500, acreditado: 0, saldo: 10500, vencido: 0, anticipo: 10500, cheques: 0 };

test('ejemplo del plan: 100 t con 60 despachadas y 55 aceptadas', () => {
  const p = pendientes(base);
  assert.deepEqual([p.porDespachar, p.porAceptar, p.enTransito, p.porFacturar], [40000, 45000, 5000, 30000]);
  assert.equal(p.compromisoSinFacturar, 35000);
});
test('un pedido cerrado no deja saldo por despachar ni compromiso, pero su deuda sigue', () => {
  const c = { ...base, cerrado: true, entregado_kg: 60000, por_facturar_kg: 0 };
  assert.deepEqual([pendientes(c).porDespachar, pendientes(c).compromisoSinFacturar], [0, 0]);
  assert.equal(enCurso(c), true);
  assert.equal(enCurso({ ...c, saldo: 0 }), false);
});
test('avisos: lo vencido primero y sin venta no se inventan importes', () => {
  assert.deepEqual(avisos(base, dinero), []);
  assert.equal(avisos({ ...base, entregado_sin_factura_kg: 25000, vencido: 100 }, dinero)[0]!.clave, 'vencido');
  const sin = { ...base, venta_id: null, venta_estado: null, moneda: null, compromiso: null, precio_t: null };
  assert.deepEqual(avisos(sin, dinero).map((a) => a.clave), ['sin_venta']);
  assert.equal(pendientes(sin).compromisoSinFacturar, null);
  const f = { id: 'f', numero: 'E-1', fecha: '2026-12-01', vence: null, moneda: 'USD' as const, kg: 30500, precio_t: 510, total: 1, saldo: 1, parte: 1, camiones: 1, neto_kg: 30000 };
  assert.deepEqual(avisos({ ...base, facturas: [f] }, dinero).map((a) => a.clave), ['peso_factura', 'precio_factura']);
});
test('filtros de la lista', () => {
  const todos = [base, { ...base, id: '2', codigo: 'PED-2', venta_id: null, por_facturar_kg: 0, saldo: 0 }];
  assert.deepEqual(filtrarCiclos(todos, { estado: 'con_deuda' }, dinero).map((c) => c.id), ['1']);
  assert.deepEqual(filtrarCiclos(todos, { estado: 'sin_venta' }, dinero).map((c) => c.id), ['2']);
  assert.deepEqual(filtrarCiclos(todos, { q: 'ped-2', estado: 'todos' }, dinero).map((c) => c.id), ['2']);
});

test('T01: el pedido más antiguo en riesgo entre 201 abiertos entra en el filtro y en el total', async () => {
  const pedido = (i: number) => ({ id: String(i), codigo: `PED-${i}`, orden_compra: null, estado: 'confirmado', incoterm: 'CPT', toneladas: 30, tolerancia_pct: 3, entrega_hasta: i === 201 ? '2026-12-01' : '2027-06-30', cliente_id: 'c', cliente: 'C', producto: 'P', destino: 'D',
    envios: [] });
  const base201 = Array.from({ length: 201 }, (_, i) => pedido(i + 1));
  const { filas } = await todasLasFilas(async (d, h) => ({ data: base201.slice(d, h + 1), error: null }), 100);
  assert.equal(filas.length, 201);
  const vencidos = filas.filter((p) => p.entrega_hasta < '2026-12-22' && calcularPedido(p, '2026-12-22').riesgos.length > 0);
  assert.deepEqual(vencidos.map((p) => p.codigo), ['PED-201']);
});
test('T02: con 1.001 conversaciones y 301 cotizaciones, la última también se cuenta', async () => {
  for (const total of [301, 1000, 1001]) {
    const filas = Array.from({ length: total }, (_, i) => ({ id: i, pendiente: i === total - 1 }));
    // La base corta cada consulta en 1.000 filas, pida lo que se pida.
    const r = await completas(async (d, h) => ({ data: filas.slice(d, Math.min(h + 1, d + 1000)), error: null }));
    assert.equal(r.data!.length, total); assert.equal(r.data!.filter((f) => f.pendiente).length, 1);
  }
  const falla = await completas(async (d) => (d === 0 ? { data: Array(1000).fill({}), error: null } : { data: null, error: { message: 'corte' } }));
  assert.equal(falla.data, null, 'una lectura a medias no se muestra como completa');
});

const fila = (x: Partial<FilaFactura>): FilaFactura => ({ id: 'x', clase: 'nacional', documento: 'F-1', factura: 'F-1', factura_fecha: null, nota_id: null, fecha: '2026-12-10', cliente: 'C', nit: '1', moneda: 'BOB', tc: 1, kg: 1000, total: 100, saldo: 0, estado: 'emitida', acreditado: 0, pedido: null, ...x });
test('A24: totales separados por clase y moneda; la anulada no suma', () => {
  const t = totalesFacturacion([fila({}), fila({ clase: 'exportacion', moneda: 'USD', total: 500 }), fila({ clase: 'nota_sin_factura', factura: null, total: 2300 }), fila({ total: 70, estado: 'anulada' }), fila({ total: 0.1 }), fila({ total: 0.2 })]);
  assert.deepEqual(t.map((x) => [x.clase, x.moneda, x.documentos, x.total]), [['nacional', 'BOB', 3, 100.3], ['exportacion', 'USD', 1, 500], ['nota_sin_factura', 'BOB', 1, 2300]]);
});
test('A24: diferencias documento por documento contra el registro', () => {
  const filas = [fila({ id: 'a', factura: '0101' }), fila({ id: 'b', factura: '102', total: 200 }), fila({ id: 'c', factura: '103', estado: 'anulada' }), fila({ id: 'd', factura: '104' }), fila({ id: 'e', clase: 'nota_sin_factura', factura: null })];
  const { lineas, errores } = leerRegistro('Número\tImporte\n101\t100,00\n102\tBs 250,00\n103;100\n999\t1.300,50\n999\t1.300,50\n105\tsin dato');
  assert.equal(lineas.length, 5); assert.equal(errores.length, 1);
  assert.equal(lineas[3]!.importe, 1300.5);
  const r = compararFacturas(filas, lineas);
  assert.equal(r.coinciden, 1);
  assert.deepEqual(r.diferencias.map((d) => [d.tipo, d.numero]), [['importe', '102'], ['anulada', '103'], ['solo_registro', '999'], ['repetida', '999'], ['solo_erp', '104']]);
  assert.equal(claveFactura(' F-001 '), claveFactura('f-1')); assert.notEqual(claveFactura('F-100'), claveFactura('F-1'));
});
