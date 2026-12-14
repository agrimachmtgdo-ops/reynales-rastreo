import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  avisoTipoCambio, controlSalida, fechaCorta, filtrarLibro, filtroLibroValido, leerMonto, monto, montoRecibido, periodoLibro, resumenLibro, sumarDias, cuentasDelMedio, nombreCuentaPago, type CuentaPago, totalContado, resultadoArqueo, cuadreConciliacion,
  textoAprobaciones, textoCuentas, textoFaltan, totalEnBs, totalesPorMoneda, vistaValida, type FilaLibro,
} from '../src/lib/tesoreria.ts';

test('vista: por defecto Cuentas y cajas', () => {
  assert.equal(vistaValida(undefined), 'cuentas');
  assert.equal(vistaValida('terceros'), 'terceros');
  assert.equal(vistaValida('otra'), 'cuentas');
  assert.equal(vistaValida('empresas'), 'cuentas');
});

test('totales por moneda: nunca suma monedas; una cuenta sin saldo no cuenta como cero', () => {
  const t = totalesPorMoneda([
    { moneda: 'USD', clase: 'banco', saldo: 78910 },
    { moneda: 'USD', clase: 'banco', saldo: 7500 },
    { moneda: 'BOB', clase: 'banco', saldo: 131020.5 },
    { moneda: 'BOB', clase: 'caja', saldo: 11360 },
    { moneda: 'BOB', clase: 'caja', saldo: null },
  ]);
  assert.deepEqual(t, [
    { moneda: 'USD', total: 86410, bancos: 2, cajas: 0, faltan: 0 },
    { moneda: 'BOB', total: 142380.5, bancos: 1, cajas: 2, faltan: 1 },
  ]);
  assert.equal(totalEnBs(t, 12.07), 1185349.2);
  assert.equal(totalEnBs(t, null), null);
  assert.equal(totalEnBs([t[1]], null), 142380.5);
  assert.deepEqual(totalesPorMoneda([]), []);
});

test('textos', () => {
  assert.equal(textoFaltan(0), 'Completos');
  assert.equal(textoFaltan(1), 'Falta 1');
  assert.equal(textoFaltan(3), 'Faltan 3');
  assert.equal(textoCuentas(1, 2), '1 cuenta bancaria y 2 cajas');
  assert.equal(textoCuentas(2, 0), '2 cuentas bancarias');
  assert.equal(textoCuentas(0, 0), 'Sin cuentas');
  assert.equal(fechaCorta('2026-12-31'), '31-dic-2026');
  assert.equal(fechaCorta(null), '—');
  assert.match(monto(1234.5, 'BOB'), /^Bs 1.234,50$/);
  assert.match(monto(86410, 'USD'), /^\$us 86.410,00$/);
});

test('leer montos escritos a mano', () => {
  assert.equal(leerMonto('6.400,50'), 6400.5);
  assert.equal(leerMonto('6400.50'), 6400.5);
  assert.equal(leerMonto('6,400.50'), 6400.5);
  assert.equal(leerMonto('45.650'), 45650);
  assert.equal(leerMonto('118240'), 118240);
  assert.equal(leerMonto('Bs 1.185.349,20'), 1185349.2);
  assert.equal(leerMonto('12,5'), 12.5);
  assert.equal(leerMonto('-150,00'), -150);
  assert.equal(leerMonto(''), null);
  assert.equal(leerMonto('abc'), null);
});

const fila = (p: Partial<FilaLibro>): FilaLibro => ({
  movimiento_id: 'm', operacion_id: 'o', numero: 'MOV-00001', tipo: 'movimiento', origen: 'manual', estado: 'confirmado',
  fecha: '2027-01-05', fecha_valor: '2027-01-05', fecha_esperada: null, direccion: 'entra', monto: 0, moneda: 'USD',
  concepto_codigo: 'ING-01', concepto_nombre: 'Cobro', centro_codigo: null, tercero: null, referencia: null, nota: null,
  contraparte: null, tc: null, anulado: false, cuenta: true, reversa_de_numero: null, reversa_numero: null, motivo: null,
  registrado_por: null, comprobante: false, saldo_anterior: 0, ...p,
});

test('E2a · el saldo corrido solo suma lo confirmado; lo pendiente y el tránsito van aparte', () => {
  const filas = [
    fila({ direccion: 'entra', monto: 72500 }),
    fila({ direccion: 'sale', monto: 35 }),
    fila({ direccion: 'sale', monto: 180, estado: 'por_revisar', cuenta: false }),
    fila({ direccion: 'entra', monto: 32220, estado: 'por_aprobar', cuenta: false }),
    fila({ direccion: 'entra', monto: 241000, fecha_valor: null, fecha_esperada: '2027-01-09', cuenta: false }),
  ];
  const r = resumenLibro(filas, 61200);
  assert.deepEqual(r.saldos, [133700, 133665, null, null, null]);
  assert.equal(r.final, 133665);
  assert.equal(r.entradas, 72500);
  assert.equal(r.salidas, 35);
  assert.equal(r.pendienteSale, 180);
  assert.equal(r.pendienteEntra, 32220);
  assert.equal(r.transito, 241000);
});

test('E2a · filtros del libro', () => {
  const filas = [fila({}), fila({ estado: 'por_revisar' }), fila({ estado: 'anulado' }), fila({ tipo: 'reversa' }),
    fila({ fecha_valor: null, fecha_esperada: '2027-01-09' })];
  assert.equal(filtrarLibro(filas, 'todos').length, 5);
  assert.equal(filtrarLibro(filas, 'revisar').length, 1);
  assert.equal(filtrarLibro(filas, 'confirmar').length, 2);
  assert.equal(filtrarLibro(filas, 'anulados').length, 2);
  assert.equal(filtroLibroValido('x'), 'todos');
});

test('E2a · monto recibido y aviso del tipo de cambio', () => {
  assert.equal(montoRecibido(20000, 'USD', 'BOB', 12.05), 241000);
  assert.equal(montoRecibido(241000, 'BOB', 'USD', 12.05), 20000);
  assert.equal(montoRecibido(2000, 'BOB', 'BOB', null), 2000);
  assert.equal(montoRecibido(2000, 'USD', 'BOB', null), null);
  assert.match(avisoTipoCambio(0.083, 12.05) ?? '', /invertido/);
  assert.match(avisoTipoCambio(13, 12.05) ?? '', /3 %/);
  assert.equal(avisoTipoCambio(12.1, 12.05), null);
});

test('E2a · control de una salida según los límites (Bs 1.000 / 20.000 / 100.000)', () => {
  assert.equal(controlSalida(999).aprobaciones, 0);
  assert.equal(controlSalida(1250).aprobaciones, 1);
  assert.deepEqual([controlSalida(20000).aprobaciones, controlSalida(20000).propietario], [2, false]);
  assert.deepEqual([controlSalida(241000).aprobaciones, controlSalida(241000).propietario], [2, true]);
  assert.equal(textoAprobaciones(1, 2, true), '2.ª aprobación · propietario');
  assert.equal(textoAprobaciones(0, 1, false), 'Aprobar');
  assert.equal(textoAprobaciones(0, 0, false), 'Revisar');
});

test('periodo del libro: antes del corte no se registra y abre en el primer día', () => {
  assert.equal(sumarDias('2026-12-31', 1), '2027-01-01');
  assert.deepEqual(periodoLibro('2026-12-13', '2026-12-31'), { inicio: '2027-01-01', abierto: false, desde: '2027-01-01', hasta: '2027-01-01' });
  assert.deepEqual(periodoLibro('2027-01-20', '2026-12-31'), { inicio: '2027-01-01', abierto: true, desde: '2027-01-01', hasta: '2027-01-20' });
  assert.deepEqual(periodoLibro('2027-03-05', '2026-12-31'), { inicio: '2027-01-01', abierto: true, desde: '2027-03-01', hasta: '2027-03-05' });
  assert.equal(periodoLibro('2027-03-05', null).abierto, true);
  assert.equal(periodoLibro('2027-03-05', '2026-12-31', '2027-02-01', '2027-02-28').desde, '2027-02-01');
});

test('cuentas del medio: efectivo solo cajas, lo demás solo bancos, misma moneda', () => {
  const cs: CuentaPago[] = [
    { id: 'b', nombre: 'Banco Unión', moneda: 'BOB', clase: 'banco', ultimos4: '5997' },
    { id: 'u', nombre: 'Towerbank', moneda: 'USD', clase: 'banco', ultimos4: '4410' },
    { id: 'c', nombre: 'Caja Yacuiba', moneda: 'BOB', clase: 'caja', ultimos4: null },
  ];
  assert.deepEqual(cuentasDelMedio(cs, 'BOB', 'efectivo').map((c) => c.id), ['c']);
  assert.deepEqual(cuentasDelMedio(cs, 'BOB', 'transferencia').map((c) => c.id), ['b']);
  assert.deepEqual(cuentasDelMedio(cs, 'BOB', 'qr').map((c) => c.id), ['b']);
  assert.deepEqual(cuentasDelMedio(cs, 'USD', 'transferencia').map((c) => c.id), ['u']);
  assert.deepEqual(cuentasDelMedio(cs, 'USD', 'efectivo'), []);
  assert.equal(nombreCuentaPago(cs[0]), 'Banco Unión · Bs ••••5997');
});

test('arqueo: billete × cantidad + monedas; cantidades vacías o con decimales no cuentan', () => {
  assert.equal(totalContado({ 200: '60', 100: '40', 50: '20', 20: '10', 10: '4' }, '10,00'), 17250);
  assert.equal(totalContado({ 200: '', 100: '1.5', 50: 'x' }, null), 0);
  assert.equal(totalContado({ 20: 3 }, 0.5), 60.5);
});

test('arqueo: faltante, sobrante o cuadra', () => {
  assert.deepEqual(resultadoArqueo(17250, 17300), { diferencia: -50, texto: 'Faltante' });
  assert.deepEqual(resultadoArqueo(17310, 17300), { diferencia: 10, texto: 'Sobrante' });
  assert.equal(resultadoArqueo(100.001, 100).texto, 'Cuadra');
});

test('conciliación: libro + no debitado + partidas = extracto', () => {
  const lineas = [
    { id: 'a', direccion: 'entra' as const, monto: 72500 },
    { id: 'b', direccion: 'sale' as const, monto: 4320 },
    { id: 'c', direccion: 'sale' as const, monto: 20000 },
  ];
  const partidas = [{ direccion: 'sale' as const, monto: 500 }, { direccion: 'entra' as const, monto: 3000 }];
  const r = cuadreConciliacion(98180, lineas, new Set(['a', 'b']), partidas, 120680);
  assert.equal(r.libroNoBanco, 20000);
  assert.equal(r.bancoNoLibro, 2500);
  assert.equal(r.debeDecir, 120680);
  assert.equal(r.cuadra, true);
  const sin = cuadreConciliacion(98180, lineas, new Set(['a', 'b']), partidas, 120000);
  assert.equal(sin.diferencia, -680);
  assert.equal(cuadreConciliacion(98180, lineas, new Set(), [], null).diferencia, null);
});
