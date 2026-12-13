import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  cartera, convertir, disponibleAbonos, estadoCuota, movimientos, nombreCuota, resumenCliente, sugerirAplicacion,
  type AbonoCxc, type CuotaCxc,
  abonoVigente, diferenciasAlConfirmar, nombreMes, pendientesMes, disponibleAbonos as disponibleR4,
} from '../src/lib/cobranzas.ts';

const HOY = '2026-12-10';
const f = (x: string) => x;
const Q = (x: Partial<CuotaCxc>): CuotaCxc => ({
  id: 'q', cliente_id: 'c', pedido_id: 'p', pedido_codigo: 'PED-V9PR3W', numero: 1, origen: 'pedido', toneladas: null, precio_t: null,
  moneda: 'USD', monto: 1000, ajustes: 0, pagado: 0, pagado_confirmado: 0, saldo: 1000, termino: 'credito', vence_regla: 'fecha',
  vence_dias: null, vence_hecho: null, vence_el: null, factura_numero: null, factura_fecha: null, nota: null, estado: 'sin_vencimiento',
  dias_vencida: null, ...x,
});
const B = (x: Partial<AbonoCxc>): AbonoCxc => ({
  id: 'b', cliente_id: 'c', cuenta_id: 'k', fecha_valor: HOY, moneda: 'USD', monto: 1000, tipo_cambio: 6.96, medio: 'transferencia',
  numero_operacion: null, banco_origen: null, ordenante: null, glosa: null, comprobante_ruta: null, origen: 'manual', estado: 'confirmado',
  registrado_en: `${HOY}T12:00:00Z`, anulado_motivo: null, ...x,
});

// Caso real del 10-dic (E & I Cari): factura 68 pagada y factura 70 por vencer el 14-dic.
const fac68 = Q({ id: 'q68', numero: 1, monto: 48330, pagado: 48330, saldo: 0, estado: 'pagada', factura_numero: '68', factura_fecha: '2026-11-26', toneladas: 90, precio_t: 537, termino: 'contra_entrega' });
const fac70 = Q({ id: 'q70', numero: 2, monto: 32220, saldo: 32220, estado: 'por_vencer', vence_el: '2026-12-14', factura_numero: '70', factura_fecha: '2026-11-30', toneladas: 60, precio_t: 537, vence_regla: 'hecho', vence_hecho: 'antes de la nacionalización' });
const pago68 = B({ id: 'b68', monto: 48330, fecha_valor: '2026-12-10' });

test('nombre de la cuota con factura y pedido', () => {
  assert.equal(nombreCuota(fac70), 'Factura 70 · cuota 2 de PED-V9PR3W');
  assert.equal(nombreCuota(Q({ factura_numero: null, numero: 3 })), 'Cuota 3 de PED-V9PR3W');
  assert.equal(nombreCuota(Q({ origen: 'saldo_inicial', pedido_codigo: null, factura_numero: '136/26' })), 'Saldo inicial · factura 136/26');
});

test('estado de la cuota respecto de hoy', () => {
  assert.deepEqual(estadoCuota(fac70, HOY), { texto: 'Vence en 4 días', tono: 'aviso' });
  assert.equal(estadoCuota(fac68, HOY).texto, 'Pagada');
  assert.equal(estadoCuota(Q({ estado: 'vencida', vence_el: '2026-12-01', dias_vencida: 9 }), HOY).tono, 'alerta');
  assert.equal(estadoCuota(Q({ estado: 'por_vencer', vence_el: HOY }), HOY).texto, 'Vence hoy');
  assert.equal(estadoCuota(Q({ estado: 'por_vencer', vence_el: '2027-01-30' }), HOY).texto, 'Por vencer');
});

test('resumen del cliente: saldo, próximos 7 días y antigüedad', () => {
  const r = resumenCliente([fac68, fac70], [pago68], [{ abono_id: 'b68', cuota_id: 'q68', monto: 48330 }], HOY);
  assert.equal(r.moneda, 'USD');
  assert.equal(r.saldo, 32220);
  assert.equal(r.vencido, 0);
  assert.equal(r.proximo7, 32220);
  assert.equal(r.aFavor, 0);
  assert.equal(r.antiguedad.porVencer, 32220);
  assert.equal(r.proximaCuota?.id, 'q70');
});

test('lo no aplicado queda a favor del cliente', () => {
  const r = resumenCliente([fac70], [B({ id: 'x', monto: 500 })], [], HOY);
  assert.equal(r.aFavor, 500);
  const vencida = Q({ id: 'v', estado: 'vencida', vence_el: '2026-10-01', dias_vencida: 70, saldo: 200 });
  assert.equal(resumenCliente([vencida], [], [], HOY).antiguedad.d61a90, 200);
});

test('movimientos con saldo corrido (igual al diseño aprobado)', () => {
  const m = movimientos('USD', [fac68, fac70], [pago68], [], HOY, { formato: f, etiquetaAbono: () => 'Abono' });
  assert.deepEqual(m.map((x) => [x.fecha, x.cargo, x.abono, x.saldo]), [
    ['2026-11-26', 48330, 0, 48330],
    ['2026-11-30', 32220, 0, 80550],
    ['2026-12-10', 0, 48330, 32220],
  ]);
  assert.match(m[0]!.detalle, /90 t × USD 537/);
});

test('abono anulado no cuenta y nota de crédito aprobada baja el saldo', () => {
  const m = movimientos('USD', [fac70], [B({ id: 'a', estado: 'anulado', anulado_motivo: 'duplicado' })], [
    { id: 'j', cliente_id: 'c', cuota_id: 'q70', tipo: 'credito', monto: 220, motivo: 'Cierre con menos toneladas', estado: 'aprobado', propuesto_en: '2026-12-09T10:00:00Z', resuelto_en: '2026-12-09T11:00:00Z' },
    { id: 'k', cliente_id: 'c', cuota_id: 'q70', tipo: 'debito', monto: 99, motivo: 'Propuesto sin aprobar', estado: 'propuesto', propuesto_en: '2026-12-09T10:00:00Z', resuelto_en: null },
  ], HOY, { formato: f });
  assert.equal(m.length, 2);
  assert.equal(m.at(-1)!.saldo, 32000);
});

test('abono en bolivianos se convierte al T/C del día', () => {
  assert.equal(convertir(12050, 'BOB', 'USD', 12.05), 1000);
  assert.equal(convertir(1000, 'USD', 'BOB', 12.05), 12050);
  const disp = disponibleAbonos([B({ id: 'bs', moneda: 'BOB', monto: 12050, tipo_cambio: 12.05 })], [{ abono_id: 'bs', cuota_id: 'q70', monto: 600 }], [fac70]);
  assert.equal(disp.get('bs'), 12050 - 7230);
});

test('sugerencia FIFO: primero la vencida, luego la próxima, y lo que sobra queda a cuenta', () => {
  const vieja = Q({ id: 'a', numero: 1, saldo: 300, vence_el: '2026-12-01' });
  const nueva = Q({ id: 'b', numero: 2, saldo: 500, vence_el: '2026-12-20' });
  const sin = Q({ id: 'c', numero: 3, saldo: 900, vence_el: null });
  assert.deepEqual(sugerirAplicacion(600, 'USD', 12.05, [sin, nueva, vieja]), [{ cuota_id: 'a', monto: 300 }, { cuota_id: 'b', monto: 300 }]);
  assert.deepEqual(sugerirAplicacion(2000, 'USD', 12.05, [vieja, nueva, sin]).map((x) => x.monto), [300, 500, 900]);
  assert.deepEqual(sugerirAplicacion(12050, 'BOB', 12.05, [nueva]), [{ cuota_id: 'b', monto: 500 }]);
});

test('cartera ordena por lo vencido', () => {
  const filas = cartera([
    fac70,
    Q({ id: 'm', cliente_id: 'moli', saldo: 72500, estado: 'vencida', vence_el: '2026-12-09', dias_vencida: 1, termino: 'anticipado' }),
    fac68,
  ], HOY);
  assert.equal(filas.length, 2);
  assert.equal(filas[0]!.cliente_id, 'moli');
  assert.equal(filas[1]!.proximo7, 32220);
});

test('R1: cubierta solo con declarados queda «por confirmar», no pagada', () => {
  const r = estadoCuota(Q({ estado: 'por_confirmar', saldo: 0, pagado: 1000, pagado_confirmado: 0 }), HOY);
  assert.equal(r.tono, 'aviso');
  assert.match(r.texto, /por confirmar/);
});

test('R1: el disponible de un abono descuenta sin redondear cada línea (sin fugas de centavos)', () => {
  // Abono de USD 10 aplicado en 696 centavos de Bs (Bs 0,01 cada uno): no queda nada disponible.
  const cuotaBs = Q({ id: 'qbs', moneda: 'BOB' });
  const apps = Array.from({ length: 6960 }, () => ({ abono_id: 'u', cuota_id: 'qbs', monto: 0.01 }));
  const disp = disponibleAbonos([B({ id: 'u', moneda: 'USD', monto: 10, tipo_cambio: 6.96 })], apps, [cuotaBs]);
  assert.equal(disp.get('u'), 0);
});

test('R2: el editor cuadra con el valor del pedido menos los ajustes de las cuotas que siguen', async () => {
  const { cuadreCuotas } = await import('../src/lib/cobranzas.ts');
  const aj = new Map([[1, 450]]);
  assert.equal(cuadreCuotas(81000, aj, [{ numero: 1, monto: 48330 }, { numero: 2, monto: 32220 }]).cuadra, true);
  const r = cuadreCuotas(80550, new Map(), [{ numero: 1, monto: 70000 }]);
  assert.equal(r.cuadra, false);
  assert.equal(r.diferencia, 10550);
});

test('R3: estado de cuenta por período: saldo anterior, solo lo confirmado resta y cuadra con por cobrar', async () => {
  const { estadoCuenta, cuadraEstado } = await import('../src/lib/cobranzas.ts');
  const q68 = { ...fac68, pagado_confirmado: 48330, saldo_confirmado: 0 };
  const q70 = { ...fac70, pagado: 10000, saldo: 22220, saldo_confirmado: 32220 };
  const avisado = B({ id: 'b2', monto: 10000, estado: 'declarado', numero_operacion: '9205117' });
  const aps = [{ abono_id: 'b68', cuota_id: 'q68', monto: 48330 }, { abono_id: 'b2', cuota_id: 'q70', monto: 10000 }];
  const ec = estadoCuenta('USD', [q68, q70], [pago68, avisado], aps, [], { desde: '2026-12-01', hasta: HOY, hoy: HOY }, { formato: f });
  assert.equal(ec.anterior, 80550); // facturas de noviembre pasan al saldo anterior
  assert.equal(ec.filas.length, 2);
  assert.equal(ec.filas[0]!.abono, 48330);
  assert.equal(ec.filas[1]!.abono, 0); // avisado: no resta
  assert.equal(ec.filas[1]!.porConfirmar, 10000);
  assert.equal(ec.final, 32220);
  assert.equal(ec.porCobrar, 32220);
  assert.equal(ec.porConfirmar, 10000);
  assert.ok(cuadraEstado(ec));
});

test('R3: dos monedas nunca se suman; un depósito en Bs aplicado a una cuota en USD resta en USD', async () => {
  const { estadoCuenta, monedasCliente, cuadraEstado } = await import('../src/lib/cobranzas.ts');
  const usd = Q({ id: 'qu', monto: 1000, saldo: 500, saldo_confirmado: 500, pagado: 500, pagado_confirmado: 500, factura_fecha: '2026-12-01', estado: 'por_vencer' });
  const bs = Q({ id: 'qb', moneda: 'BOB', monto: 4150, saldo: 4150, saldo_confirmado: 4150, factura_fecha: '2026-12-02', estado: 'por_vencer' });
  const depBs = B({ id: 'bb', moneda: 'BOB', monto: 3500, tipo_cambio: 7, fecha_valor: '2026-12-05' }); // 500 USD aplicados = 3.500 Bs
  const aps = [{ abono_id: 'bb', cuota_id: 'qu', monto: 500 }];
  assert.deepEqual(monedasCliente([usd, bs], [depBs]), ['BOB', 'USD']);
  const eu = estadoCuenta('USD', [usd, bs], [depBs], aps, [], { desde: null, hasta: HOY, hoy: HOY }, { formato: f });
  assert.equal(eu.final, 500);
  assert.equal(eu.porCobrar, 500);
  assert.ok(cuadraEstado(eu));
  const eb = estadoCuenta('BOB', [usd, bs], [depBs], aps, [], { desde: null, hasta: HOY, hoy: HOY }, { formato: f });
  assert.equal(eb.final, 4150); // el depósito en Bs ya se usó entero en USD: no resta en Bs
  assert.equal(eb.aFavor, 0);
  assert.ok(cuadraEstado(eb));
});

test('R3: lo sobrante confirmado queda a favor y el cargo sin factura usa su fecha de alta', async () => {
  const { estadoCuenta, cuadraEstado, fechaCargo } = await import('../src/lib/cobranzas.ts');
  const q = Q({ id: 'qx', monto: 1000, saldo: 0, saldo_confirmado: 0, pagado: 1000, pagado_confirmado: 1000, estado: 'pagada', creado_el: '2026-12-03' });
  const dep = B({ id: 'bx', monto: 1200, fecha_valor: '2026-12-04' });
  const ec = estadoCuenta('USD', [q], [dep], [{ abono_id: 'bx', cuota_id: 'qx', monto: 1000 }], [], { desde: null, hasta: HOY, hoy: HOY }, { formato: f });
  assert.equal(fechaCargo(q, HOY), '2026-12-03');
  assert.equal(ec.filas[0]!.fecha, '2026-12-03');
  assert.equal(ec.aFavor, 200);
  assert.equal(ec.final, -200);
  assert.ok(cuadraEstado(ec));
});

test('R3: la cartera cuenta solo lo confirmado en banco', () => {
  const q = Q({ id: 'qc', saldo: 0, saldo_confirmado: 1000, pagado: 1000, estado: 'por_confirmar' });
  assert.equal(cartera([q], HOY)[0]!.saldo, 1000);
});

test('R4 · diferencia al confirmar: USD 20 la cierra Tesorería; si entró menos, la diferencia crece', () => {
  const q = Q({ id: 'q70', monto: 32220, saldo: 20, estado: 'por_vencer', factura_numero: '70' });
  const b = B({ id: 'b1', monto: 32200, estado: 'declarado' });
  const ap = [{ id: 'a1', abono_id: 'b1', cuota_id: 'q70', monto: 32200 }];
  const d = diferenciasAlConfirmar(b, ap, [q], 32200);
  assert.equal(d.length, 1);
  assert.equal(d[0]!.debe, 20);
  assert.equal(d[0]!.cierraTesoreria, true);
  const d2 = diferenciasAlConfirmar(b, ap, [q], 32100);
  assert.equal(d2[0]!.debe, 120);
  assert.equal(d2[0]!.cierraTesoreria, false);
  assert.equal(diferenciasAlConfirmar(b, ap, [Q({ id: 'q70', saldo: 0 })], 32200).length, 0);
});

test('R4 · rechazado no cuenta como disponible ni a favor', () => {
  assert.equal(abonoVigente({ estado: 'rechazado' }), false);
  assert.equal(abonoVigente({ estado: 'declarado' }), true);
  const disp = disponibleR4([B({ id: 'r', monto: 900, estado: 'rechazado' })], [], []);
  assert.equal(disp.has('r'), false);
});

test('R4 · nombre del mes y pendientes', () => {
  assert.equal(nombreMes('2026-11-01'), 'noviembre 2026');
  assert.equal(pendientesMes({ abonos_por_confirmar: 2, ajustes_por_aprobar: 1 }), '2 abonos por confirmar · 1 ajuste por aprobar');
  assert.equal(pendientesMes({ abonos_por_confirmar: 0, ajustes_por_aprobar: 0 }), null);
});

// K1 · exigible vs por facturar (revisión 13-dic: Molinorte figuraba debiendo USD 213.150 sin cargar ni facturar).
import { esExigible, estadoCuenta as estadoK1, cartera as carteraK1 } from '../src/lib/cobranzas.ts';

test('K1 · qué cuota es exigible', () => {
  assert.equal(esExigible(Q({ termino: 'contra_documentos' })), false, 'sin factura ni pago: por facturar');
  assert.equal(esExigible(Q({ termino: 'credito', factura_fecha: '2026-12-01' })), true, 'con factura');
  assert.equal(esExigible(Q({ termino: 'anticipado' })), true, 'anticipo: se cobra antes de cargar');
  assert.equal(esExigible(Q({ origen: 'saldo_inicial', pedido_id: null })), true, 'saldo de antes del sistema');
  assert.equal(esExigible(Q({ termino: 'credito', pagado: 10 })), true, 'con algún pago');
});

test('K1 · el pedido sin facturar va aparte y no suma a la deuda ni al estado de cuenta', () => {
  const molinorte = Q({ id: 'mol', monto: 213150, saldo: 213150, termino: 'contra_documentos', vence_regla: 'hecho', vence_hecho: 'entrega de documentos' });
  const cuotas = [molinorte, fac70];
  const ec = estadoK1('USD', cuotas, [], [], [], { desde: null, hasta: HOY, hoy: HOY }, { formato: f });
  assert.equal(ec.porCobrar, 32220);
  assert.equal(ec.porFacturar, 213150);
  assert.deepEqual(ec.cuotasPorFacturar.map((q) => q.id), ['mol']);
  assert.ok(!ec.filas.some((x) => x.id === 'mol'), 'no sale como cargo');
  assert.equal(ec.final, 32220);
  const fila = carteraK1(cuotas, HOY)[0]!;
  assert.equal(fila.saldo, 32220);
  assert.equal(fila.porFacturar, 213150);
  assert.equal(fila.cuotas, 1);
});
