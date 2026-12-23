import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisos, enCurso, filtrarCiclos, pendientes, type Ciclo } from '../src/lib/ciclo.ts';
import { centavos, deCentavos, leerCentavos } from '../src/lib/centavos.ts';
import { claveFactura, compararFacturas, compararVersiones, porRegularizar, leerRegistro, totalesFacturacion, type FilaFactura } from '../src/lib/facturacion.ts';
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

const fila = (x: Partial<FilaFactura>): FilaFactura => ({ id: 'x', clase: 'nacional', documento: 'F-1', factura: 'F-1', emision: '2026-12-10', sucursal: null, punto_venta: null, autorizacion: null, planta: null, nota_id: null, fecha_pedido: null, fecha_venta: '2026-12-10', fecha_despacho: null, fecha_entrega: null, fecha_vencimiento: null, fecha_cobro: null, cliente: 'C', nit: '1', moneda: 'BOB', tc: 1, kg: 1000, total: 100, saldo: 0, estado: 'emitida', acreditado: 0, pedido: null, ...x });
test('A24: totales separados por clase y moneda; la anulada no suma', () => {
  const t = totalesFacturacion([fila({}), fila({ clase: 'exportacion', moneda: 'USD', total: 500 }), fila({ clase: 'nota_sin_factura', factura: null, total: 2300 }), fila({ total: 70, estado: 'anulada' }), fila({ total: 0.1 }), fila({ total: 0.2 })]);
  assert.deepEqual(t.map((x) => [x.clase, x.moneda, x.documentos, x.total]), [['nacional', 'BOB', 3, 100.3], ['exportacion', 'USD', 1, 500], ['nota_sin_factura', 'BOB', 1, 2300]]);
});
const comparar = (filas: Partial<FilaFactura>[], registro: string, periodo?: { desde: string; hasta: string }) => {
  const { lineas, errores } = leerRegistro(registro); assert.deepEqual(errores, []);
  const r = compararFacturas(filas.map((f, i) => fila({ id: `d${i}`, ...f })), lineas, periodo);
  return { ...r, tipos: r.diferencias.map((d) => [d.numero, ...d.tipos]) };
};
const CAB = 'N° de la factura\tImporte total\tFecha\tNIT / CI\tMoneda\tSucursal\tPunto de venta\tCódigo de autorización\tEstado\n';

test('importes: un centavo se detecta siempre y el formato no crea diferencias', () => {
  for (const [a, b] of [['10,00', '10,01'], ['100,00', '100,01'], ['1.300,50', '1.300,51'], ['999.999.999,99', '1.000.000.000,00']]) {
    assert.equal(leerCentavos(b!)! - leerCentavos(a!)!, 1);
    assert.deepEqual(comparar([{ total: deCentavos(leerCentavos(a!)!) }], `F-1\t${b}`).tipos, [['F-1', 'importe']]);
    assert.equal(comparar([{ total: deCentavos(leerCentavos(a!)!) }], `F-1\t${a}`).coinciden, 1);
  }
  for (const t of ['1300,50', '1.300,50', '1,300.50', '1300.5', 'Bs 1 300,50', '1300,50 Bs', '1.300,500', '1300,495']) assert.equal(leerCentavos(t), 130050, t);
  assert.deepEqual(['1.300', '1,300', '0,125', '1.234.567', '-5,10', '100'].map(leerCentavos), [130000, 130000, 13, 123456700, -510, 10000]);
  assert.deepEqual(['', 'abc', '1,2,3', '12.34.567', '1.2,3.4', '-'].map(leerCentavos), [null, null, null, null, null, null]);
  assert.deepEqual([centavos(100.01), centavos(1.005), centavos('1.005'), centavos(0.1 + 0.2), centavos('-0.01'), centavos(null)], [10001, 101, 101, 30, -1, 0]);
});
test('importes: el redondeo del número y del texto es el mismo', () => {
  for (let c = 0; c < 20000; c += 7) assert.equal(centavos(c / 100), c);
});
test('A24: lista sin encabezados, con números repetidos y líneas que no se entienden', () => {
  const { lineas, errores } = leerRegistro('101\t100,00\n102\tBs 250,00\n103;100\n999\t1.300,50\n999\t1.300,50\n105\tsin dato');
  assert.equal(lineas.length, 5); assert.equal(errores.length, 1);
  const r = compararFacturas([fila({ id: 'a', factura: '0101' }), fila({ id: 'b', factura: '102', total: 200 }), fila({ id: 'c', factura: '103', estado: 'anulada' }), fila({ id: 'd', factura: '104' }), fila({ id: 'e', clase: 'nota_sin_factura', factura: null })], lineas);
  assert.equal(r.coinciden, 1); assert.equal(r.sinMoneda, 4);
  assert.deepEqual(r.diferencias.map((d) => [d.numero, ...d.tipos]), [['999', 'duplicada_registro'], ['102', 'importe'], ['103', 'anulada_erp'], ['999', 'solo_registro'], ['104', 'solo_erp']]);
  assert.equal(claveFactura(' F-001 '), claveFactura('f-1')); assert.notEqual(claveFactura('F-100'), claveFactura('F-1'));
  assert.match(leerRegistro('Fecha\tCliente\n1\t2').errores[0]!, /encabezados/);
});
test('el mismo número en dos sucursales, puntos de venta o series son facturas distintas', () => {
  const dos = [{ factura: '50', sucursal: 0, punto_venta: 1 }, { factura: '50', sucursal: 1, punto_venta: 1 }];
  assert.equal(comparar(dos, `${CAB}50\t100\t\t\t\t0\t1\n50\t100\t\t\t\t1\t1`).coinciden, 2);
  assert.deepEqual(comparar(dos, `${CAB}50\t100\t\t\t\t1\t1`).tipos, [['50', 'solo_erp']]);
  assert.deepEqual(comparar([dos[0]!], `${CAB}50\t100\t\t\t\t2\t1`).tipos, [['50', 'solo_registro'], ['50', 'solo_erp']]);
  // Nacional y exportación con el mismo número: las distingue el NIT o la moneda.
  const series = [{ factura: '7', nit: '111' }, { factura: '7', nit: '222', clase: 'exportacion' as const, moneda: 'USD' as const, total: 500 }];
  assert.equal(comparar(series, `${CAB}7\t500\t\t222\tUSD\n7\t100\t\t111\tBs`).coinciden, 2);
});
test('sin datos para distinguirlas, la coincidencia queda ambigua y no se descarta ninguna', () => {
  const dos = [{ factura: '50', sucursal: 0 }, { factura: '50', sucursal: 1 }];
  const r = comparar(dos, '50\t100');
  assert.deepEqual(r.tipos, [['50', 'ambigua']]); assert.equal(r.diferencias[0]!.opciones.length, 2); assert.equal(r.coinciden, 0);
  assert.deepEqual(comparar([{ nit: '111' }], `${CAB}F-1\t900\t\t222`).tipos, [['F-1', 'ambigua']]);
  assert.deepEqual(comparar([{ factura: '8', total: 100 }], '8\t150\n8\t170').tipos, [['8', 'ambigua'], ['8', 'ambigua']]);
});
test('la autorización manda sobre el número', () => {
  const r = comparar([{ factura: '9', autorizacion: 'ABC123DEF' }, { factura: '9', autorizacion: 'XYZ999' }], `${CAB}9\t100\t\t\t\t\t\txyz999\n9\t100\t\t\t\t\t\tabc123def`);
  assert.equal(r.coinciden, 2); assert.deepEqual(r.tipos, []);
  assert.deepEqual(comparar([{ factura: '9', autorizacion: 'ABC123' }], `${CAB}10\t100\t\t\t\t\t\tABC123`).tipos, [['10', 'identificacion']]);
});
test('duplicadas en cada fuente, anuladas y diferencias de moneda, identificación y fecha', () => {
  assert.deepEqual(comparar([{}, {}], 'F-1\t100').tipos, [['F-1', 'duplicada_erp']]);
  assert.deepEqual(comparar([{ clase: 'nota_con_factura' }, {}], 'F-1\t100').tipos, [['F-1', 'duplicada_erp']], 'la venta local y la factura comercial con el mismo número y datos');
  assert.deepEqual(comparar([{}], 'F-1\t100\nF-1\t100').tipos, [['F-1', 'duplicada_registro']]);
  assert.deepEqual(comparar([{ estado: 'anulada' }], `${CAB}F-1\t100\t\t\t\t\t\t\tANULADA`).anuladas, 1);
  assert.deepEqual(comparar([{}], `${CAB}F-1\t100\t\t\t\t\t\t\tANULADA`).tipos, [['F-1', 'anulada_registro']]);
  assert.deepEqual(comparar([{ estado: 'anulada' }], '').tipos, [['F-1', 'anulada_sin_registro']]);
  // Anulada y vuelta a emitir con el mismo número: cada una con la suya.
  assert.equal(comparar([{ estado: 'anulada' }, {}], `${CAB}F-1\t100\t\t\t\t\t\t\tVALIDA\nF-1\t100\t\t\t\t\t\t\tANULADA`).coinciden, 2);
  assert.deepEqual(comparar([{ moneda: 'USD' }], 'F-1\tBs 100').tipos, [['F-1', 'moneda']], '100 USD no es 100 Bs');
  assert.deepEqual(comparar([{ moneda: 'USD' }], 'F-1\t100').tipos, [['F-1', 'ambigua']], 'sin moneda en la línea no se da por bueno');
  assert.equal(comparar([{ moneda: 'USD' }], 'F-1\tUSD 100').coinciden, 1);
  assert.deepEqual(comparar([{ nit: '1020' }], `${CAB}F-1\t100\t\t1021`).tipos, [['F-1', 'identificacion']]);
  assert.deepEqual(comparar([{}], `${CAB}F-1\t100,01\t11/12/2026\t1`).tipos, [['F-1', 'importe', 'fecha']]);
  assert.deepEqual(comparar([{ emision: null }], `${CAB}F-1\t100\t11/12/2026`).coinciden, 1);
  assert.deepEqual(comparar([], `${CAB}F-9\t100\t05/01/2027`, { desde: '2026-12-01', hasta: '2026-12-31' }).tipos, [['F-9', 'fuera_periodo']]);
});
test('sin fecha de emisión comprobada: se lista y no suma', () => {
  const f = fila({ emision: null, total: 900 });
  assert.equal(porRegularizar(f), true); assert.equal(porRegularizar(fila({ factura: null, emision: null, clase: 'nota_sin_factura' })), false);
  assert.deepEqual(totalesFacturacion([f, fila({})]).map((t) => [t.documentos, t.total]), [[1, 100]]);
});
test('versiones de un período: lo que entra, sale y cambia, con la diferencia por moneda', () => {
  const dia = (x: string) => x; const antes = [fila({ id: 'a' }), fila({ id: 'b', total: 50 }), fila({ id: 'c', emision: null, total: 30 })];
  const r = compararVersiones(antes, [fila({ id: 'a', total: 100.01, saldo: 5 }), fila({ id: 'c', total: 30 }), fila({ id: 'd', moneda: 'USD', total: 10 })], dinero, dia);
  assert.deepEqual(r.cambios.map((c) => [c.que, c.fila.id, ...c.detalle.map((d) => d.campo)]), [['entra', 'd'], ['sale', 'b'], ['cambia', 'a', 'Total'], ['cambia', 'c', 'Emisión']]);
  assert.deepEqual(r.totales.map((t) => [t.moneda, t.diferencia]), [['BOB', -19.99], ['USD', 10]]);
  assert.deepEqual(compararVersiones(antes, antes.map((f) => ({ ...f, saldo: 99, fecha_cobro: '2026-12-20' })), dinero, dia), { cambios: [], totales: [] });
});
test('toda factura y toda línea termina en algún resultado', () => {
  let x = 7; const azar = (n: number) => { x = (x * 1103515245 + 12345) % 2147483648; return x % n; };
  for (let v = 0; v < 400; v += 1) {
    const filas = Array.from({ length: azar(6) }, (_, i) => fila({ id: String(i), factura: String(1 + azar(2)), total: 100 + azar(2), nit: String(1 + azar(2)), sucursal: [null, 0, 1][azar(3)]!, estado: azar(4) ? 'emitida' : 'anulada' }));
    const lineas = leerRegistro(CAB + Array.from({ length: azar(6) }, () => `${1 + azar(2)}\t${100 + azar(2)}\t\t${['', '1', '2'][azar(3)]}\t\t${['', '0', '1'][azar(3)]}\t\t\t${['', 'ANULADA', 'VALIDA'][azar(3)]}`).join('\n')).lineas;
    const r = compararFacturas(filas, lineas);
    assert.equal(r.coinciden + r.diferencias.filter((d) => d.linea).length, lineas.length);
    const vistas = new Set(r.diferencias.flatMap((d) => [d.fila, ...d.opciones]).filter(Boolean).map((f) => f!.id));
    assert.equal(r.coinciden + vistas.size, filas.length);
  }
});
