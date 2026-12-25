import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularLinea, condicionPago, leerCreditos, RAZONES, razonesCredito, SIN_CREDITO, type CreditoCliente, clavePresentacion, facturaDeNota, leerYoVl, lineasDeFormulario, resumenNota, numeroFactura, pasosNota, textoFactura, textoPago, tonoNota } from '../src/lib/ventaLocal.ts';

const P = '11111111-1111-1111-1111-111111111111';

test('VL2 · línea del diseño: lista Bs 210, precio 200, 40 sacos → 4,76 % y Bs 8.000', () => {
  assert.deepEqual(calcularLinea(210, 200, 40), { precio: 200, descuento: 4.76, importe: 8000, importeLista: 8400 });
});

test('VL2 · precio vacío toma la lista; precio mayor no cuenta como descuento', () => {
  assert.equal(calcularLinea(210, null, 10).importe, 2100);
  assert.equal(calcularLinea(210, 220, 10).descuento, 0);
});

test('VL2 · resumen: más de 5 % de descuento pide aprobación de gerencia', () => {
  const ok = resumenNota([{ lista: 210, precio: 200, sacos: 40 }], 5);
  assert.equal(ok.aprobacion, false);
  assert.equal(ok.descuento, 400);
  assert.equal(ok.sacos, 40);
  const fuera = resumenNota([{ lista: 210, precio: 199, sacos: 1 }, { lista: 100, precio: 100, sacos: 2 }], 5);
  assert.equal(fuera.mayorDescuento, 5.24);
  assert.equal(fuera.aprobacion, true);
  assert.equal(fuera.total, 399);
});

test('VL2 · líneas del formulario: ignora filas vacías, lee «1.000» como mil, exige sacos enteros', () => {
  const datos: Record<string, string> = { producto_0: P, sacos_0: '1.000', precio_0: '', producto_2: P, sacos_2: '5', precio_2: '199,50' };
  const r = lineasDeFormulario((k) => datos[k] ?? null);
  assert.deepEqual(r, { ok: true, lineas: [{ producto_id: P, sacos: 1000, precio: null }, { producto_id: P, sacos: 5, precio: 199.5 }] });
  assert.equal(lineasDeFormulario(() => null).ok, false);
  const medio = lineasDeFormulario((k) => ({ producto_0: P, sacos_0: '2,5' } as Record<string, string>)[k] ?? null);
  assert.equal(medio.ok, false);
});

test('VL2 · permisos leídos de vl_yo y textos', () => {
  assert.deepEqual(leerYoVl({ ve: true, vende: true, descuento_max: '5' }).descuento_max, 5);
  assert.equal(leerYoVl(null).ve, false);
  assert.equal(textoPago('credito', 30), 'Crédito 30 días');
  assert.equal(textoPago('contado', 0), 'Contado');
  assert.equal(tonoNota('por_aprobar'), 'espera');
  assert.equal(tonoNota('lista'), 'ok');
});

test('pasosNota: contado por cobrar → el paso actual es el cobro', () => {
  const p = pasosNota({ estado: 'por_cobrar', forma_pago: 'contado', razones: [], registrado_en: '2026-12-20T10:44:00Z' });
  assert.deepEqual(p.map((x) => x.clave), ['registrada', 'cobrada', 'cargada', 'salio']);
  assert.deepEqual(p.map((x) => x.estado), ['hecha', 'actual', 'pendiente', 'pendiente']);
  assert.equal(p[1].quien, 'Contadora');
});

test('pasosNota: cargada → falta la salida', () => {
  const p = pasosNota({ estado: 'cargada', forma_pago: 'contado', razones: [], registrado_en: 'a', cobrado_en: 'b', cargada_en: 'c' });
  assert.deepEqual(p.map((x) => x.estado), ['hecha', 'hecha', 'hecha', 'actual']);
  assert.equal(p[2].hora, 'c');
});

test('pasosNota: con aprobación de gerencia agrega el paso Aprobada', () => {
  const p = pasosNota({ estado: 'por_aprobar', forma_pago: 'credito', razones: ['credito'], registrado_en: 'a' });
  assert.deepEqual(p.map((x) => x.clave), ['registrada', 'aprobada', 'cobrada', 'cargada', 'salio']);
  assert.deepEqual(p.map((x) => x.estado), ['hecha', 'actual', 'pendiente', 'pendiente', 'pendiente']);
  assert.equal(p[2].nombre, 'Crédito');
});

test('pasosNota: salió → todo hecho; anulada → sin paso actual', () => {
  assert.ok(pasosNota({ estado: 'salio', forma_pago: 'contado', razones: [], registrado_en: 'a' }).every((x) => x.estado === 'hecha'));
  const an = pasosNota({ estado: 'anulada', forma_pago: 'contado', razones: [], registrado_en: 'a', cobrado_en: 'b' });
  assert.deepEqual(an.map((x) => x.estado), ['hecha', 'hecha', 'pendiente', 'pendiente']);
});

test('numeroFactura: «SIN FACTURA» y parecidos no son número', () => {
  for (const t of ['SIN  FACTURA', 'sin factura', 'S/F', 'no', '-', '', null]) assert.equal(numeroFactura(t), null);
  assert.equal(numeroFactura(' 1234 '), '1234');
  assert.equal(textoFactura('SIN FACTURA'), 'Sin factura');
});

test('factura de la nota: «SIN FACTURA» escrito a mano no se imprime como número', () => {
  for (const v of [null, '', '  ', 'SIN FACTURA', 'sin factura', 'Sin', 's/f', 'S / F', 'no', 'Ninguna', '—', '-', '0']) {
    assert.equal(facturaDeNota(v), null, String(v));
  }
  assert.equal(facturaDeNota(' 001234 '), '001234');
  assert.equal(facturaDeNota('F-5587'), 'F-5587');
});

test('clavePresentacion: «Sacos de 50 kg» del catálogo cruza con saco_50 de los lotes', () => {
  assert.equal(clavePresentacion('p', 'Sacos de 50 kg'), clavePresentacion('p', 'saco_50'));
  assert.equal(clavePresentacion('p', 'Sacos de 40 kg'), 'p|saco_40');
  assert.equal(clavePresentacion('p', 'Big bag de 1.200 kg'), 'p|big_bag_1200');
  assert.notEqual(clavePresentacion('p', 'Sacos de 50 kg'), clavePresentacion('p', 'saco_40'));
});

const cr = (x: Partial<CreditoCliente>): CreditoCliente => ({ ...SIN_CREDITO, ...x });
test('crédito: cuándo lo autoriza gerencia (mismas reglas que la base)', () => {
  assert.deepEqual(razonesCredito(SIN_CREDITO, 7130), ['credito_sin_limite'], 'sin límite fijado');
  assert.deepEqual(razonesCredito(cr({ limite: 10000, libre: 3100, deuda: 6900 }), 3100), [], 'justo lo disponible');
  assert.deepEqual(razonesCredito(cr({ limite: 10000, libre: 3100, deuda: 6900 }), 3100.01), ['credito'], 'un centavo más');
  assert.deepEqual(razonesCredito(cr({ limite: 0, libre: 0 }), 1), ['credito'], 'límite en cero no es «sin fijar»');
  assert.deepEqual(razonesCredito(cr({ limite: 50000, libre: 49000, deuda: 1000, vencido: 1000 }), 10), ['credito_vencido']);
  assert.deepEqual(razonesCredito(cr({ limite: 50000, libre: 50000, vencido_usd: 100 }), 10), ['credito_vencido'], 'vencido en dólares');
  assert.deepEqual(razonesCredito(cr({ vencido: 5 }), 10), ['credito_sin_limite', 'credito_vencido']);
  for (const r of ['descuento', 'credito', 'credito_sin_limite', 'credito_vencido']) assert.ok(RAZONES[r], r);
});
test('crédito: lee los números de la base y distingue «sin límite» de cero', () => {
  assert.deepEqual(leerCreditos([{ tercero_id: 'a', limite: null, deuda: '10.50', vencido: 0, vencido_usd: null, libre: null, en_espera: '5' }]).a, { limite: null, deuda: 10.5, vencido: 0, vencido_usd: 0, libre: null, en_espera: 5 });
  assert.equal(leerCreditos([{ tercero_id: 'a', limite: 0 }]).a!.limite, 0);
  assert.deepEqual(leerCreditos(null), {});
});
test('la condición de pago separa contado, crédito y crédito por autorizar', () => {
  const p = (forma_pago: string, plazo_dias: number, estado: string) => condicionPago({ forma_pago, plazo_dias, estado });
  assert.equal(p('contado', 0, 'por_aprobar'), 'Contado');
  assert.equal(p('credito', 30, 'lista'), 'Crédito 30 días');
  assert.equal(p('credito', 30, 'por_aprobar'), 'Crédito 30 días · por autorizar');
});
