import { test } from 'node:test';
import assert from 'node:assert/strict';
import { permisosDe, type Modulo } from '../src/lib/perfiles.ts';
import { accionesPermitidas, permisosAcopio, reportesPermitidos } from '../src/lib/acopioPermisos.ts';
import {
  agruparRecepcion, antiguedadSaldos, calidadPromedio, columnasLiquidacion, consultaFiltros, descuentoKgLinea, kgPorCalibre, leerFiltrosAcopio, leerTablero,
  lunesDeFecha, microlotesPorEstado, normalizarFilas, pagosPorMedio, saldosPorProductor, totalesLiquidaciones, totalesRecepcion, tramoAntiguedad, vencimiento,
  type FilaCalidad, type FilaLiquidacion, type FilaMicrolote, type FilaPago, type FilaRecepcion, type FilaSaldo, type FiltrosAcopio,
} from '../src/lib/acopioReportes.ts';
import { csvDeHoja, hojasReporte, nombreArchivo, textoFiltrosAcopio } from '../src/lib/acopioReportesHojas.ts';

// Fase 1 · E · Reportes del acopio. Los datos son los mismos que usa la base en
// supabase/tests/439_acopio_reportes_encendido.sql (productores «E439», hoy = 2026-12-13), con las cuentas hechas a mano.

const HOY = '2026-12-13'; // domingo
const ayer = '2026-12-12';
const juan = { proveedor_id: 'p-juan', productor: 'Juan E439', codigo_productor: 'PE-439A', zona: 'Zona E439 Norte', municipio: 'Monteagudo' };
const ana = { proveedor_id: 'p-ana', productor: 'Ana E439', codigo_productor: 'PE-439B', zona: ' zona e439  SUR ', municipio: 'Huacareta' };

// ---------------------------------------------------------------------------
// Permisos: la misma tabla que acopio_permisos() en la base (prueba 439) y docs/ACOPIO.md.
// ---------------------------------------------------------------------------
const TODOS = 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,configura,decide_microlotes,libera_fuera_limite,prepara_liquidaciones,registra_boletas,registra_calidad,registra_pagos,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos';
const TABLA: [string[], string][] = [
  [['administrador'], TODOS],
  [['gerencia'], 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,decide_microlotes,prepara_liquidaciones,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos'],
  [['produccion'], 'activo,carga_productores,prepara_liquidaciones,registra_boletas,registra_calidad,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos'],
  [['almacen'], 'activo,registra_boletas,registra_calidad,reportes.calidad,reportes.microlotes,reportes.recepcion,retiene_microlotes,ve_acopio'],
  [['tesoreria'], 'activo,registra_pagos,reportes.pagos,reportes.saldos,ve_pagos'],
  [['logistica'], 'activo'],
  [['comercial'], 'activo'],
  [['planta'], 'activo'],
];

test('tabla de permisos del acopio por perfil (igual que acopio_permisos() en la base)', () => {
  for (const [perfiles, esperado] of TABLA) {
    assert.equal(accionesPermitidas(permisosAcopio(permisosDe(perfiles))).join(','), esperado, perfiles.join('+'));
  }
});

test('reportes por perfil: tesorería solo saldos y pagos; almacén sin precios; los perfiles se suman', () => {
  const rep = (perfiles: string[]) => reportesPermitidos(permisosAcopio(permisosDe(perfiles))).join(',');
  assert.equal(rep(['tesoreria']), 'saldos,pagos');
  assert.equal(rep(['almacen']), 'recepcion,calidad,microlotes');
  assert.equal(rep(['produccion']), 'recepcion,calidad,microlotes,liquidaciones,saldos,pagos');
  assert.equal(rep(['almacen', 'tesoreria']), 'recepcion,calidad,microlotes,saldos,pagos');
  assert.equal(rep(['logistica', 'comercial']), '');
});

test('con el módulo apagado nada se ve ni se hace (ni el administrador)', () => {
  const apagado: Modulo[] = ['acopio'];
  for (const [perfiles] of TABLA) {
    assert.deepEqual(accionesPermitidas(permisosAcopio(permisosDe(perfiles, apagado))), [], perfiles.join('+'));
  }
});

// ---------------------------------------------------------------------------
// Filtros
// ---------------------------------------------------------------------------
test('filtros: por defecto 30 días; fechas al revés se ordenan; hasta 800 días; reporte que el perfil no ve → el primero que ve', () => {
  const todos = ['recepcion', 'calidad', 'microlotes', 'liquidaciones', 'saldos', 'pagos'] as const;
  const f = leerFiltrosAcopio({}, HOY, [...todos]);
  assert.deepEqual(f, { reporte: 'recepcion', desde: '2026-11-14', hasta: HOY, productor: null, zona: null, calibre: null, agrupar: 'dia' });
  const g = leerFiltrosAcopio({ desde: HOY, hasta: '2026-12-01', reporte: 'pagos', agrupar: 'zona', zona: '  Zona   Norte ', productor: 'x', calibre: '00000000-0000-0000-0000-00000000000a' }, HOY, [...todos]);
  assert.equal(g.desde, '2026-12-01');
  assert.equal(g.hasta, HOY);
  assert.equal(g.reporte, 'pagos');
  assert.equal(g.agrupar, 'zona');
  assert.equal(g.zona, 'Zona Norte');
  assert.equal(g.productor, null); // no es un uuid
  assert.equal(g.calibre, '00000000-0000-0000-0000-00000000000a');
  assert.equal(leerFiltrosAcopio({ desde: '2020-01-01' }, HOY, [...todos]).desde, '2024-10-04'); // 800 días antes de hoy
  assert.equal(leerFiltrosAcopio({ reporte: 'liquidaciones' }, HOY, ['saldos', 'pagos']).reporte, 'saldos');
  assert.equal(consultaFiltros(g), 'reporte=pagos&desde=2026-12-01&hasta=2026-12-13&zona=Zona+Norte&calibre=00000000-0000-0000-0000-00000000000a&agrupar=zona');
});

test('semana de lunes a domingo', () => {
  assert.equal(lunesDeFecha('2026-12-13'), '2026-12-07'); // domingo
  assert.equal(lunesDeFecha('2026-12-07'), '2026-12-07'); // lunes
  assert.equal(lunesDeFecha('2026-12-03'), '2026-11-30'); // jueves
});

// ---------------------------------------------------------------------------
// Acopio por período
// ---------------------------------------------------------------------------
const boleta = (o: Partial<FilaRecepcion>): FilaRecepcion => ({
  ...juan, boleta_id: 'b', numero: 0, fecha: HOY, sacos: 0, bruto_kg: 0, tara_kg: 0, neto_kg: 0, kg_microlotes: 0, microlotes: 0, calibres: null, anulada: false, ...o,
});
const BOLETAS: FilaRecepcion[] = [
  boleta({ boleta_id: 'b3', numero: 943903, fecha: '2026-12-03', ...ana, sacos: 4, bruto_kg: 200.6, tara_kg: 0.6, neto_kg: 200 }),
  boleta({ boleta_id: 'b2', numero: 943902, fecha: ayer, sacos: 20, bruto_kg: 1002, tara_kg: 3, neto_kg: 999 }),
  boleta({ boleta_id: 'b4', numero: 943904, fecha: ayer, ...ana, sacos: 2, bruto_kg: 100.3, tara_kg: 0.3, neto_kg: 100, anulada: true }),
  boleta({ boleta_id: 'b1', numero: 943901, fecha: HOY, sacos: 10, bruto_kg: 510, tara_kg: 1.5, neto_kg: 508.5 }),
];

test('acopio del período: 1.707,5 kg en 3 boletas de 2 productores; la anulada no suma', () => {
  assert.deepEqual(totalesRecepcion(BOLETAS), { boletas: 3, anuladas: 1, productores: 2, sacos: 34, brutoKg: 1712.6, taraKg: 5.1, netoKg: 1707.5 });
});

test('acopio agrupado por día, semana, zona, municipio y productor', () => {
  const v = (por: Parameters<typeof agruparRecepcion>[1]) => agruparRecepcion(BOLETAS, por).map((g) => `${g.etiqueta}:${g.netoKg}:${g.boletas}:${g.pct}`);
  assert.deepEqual(v('dia'), ['03/12/2026:200:1:11.71', '12/12/2026:999:1:58.51', '13/12/2026:508.5:1:29.78']);
  // 03/12 es de la semana del lunes 30/11; 12 y 13/12, de la del 07/12.
  assert.deepEqual(v('semana'), ['Semana del 30/11/2026:200:1:11.71', 'Semana del 07/12/2026:1507.5:2:88.29']);
  // La zona se agrupa sin mayúsculas ni espacios de más (como en la base).
  assert.deepEqual(v('zona'), ['Zona E439 Norte:1507.5:2:88.29', 'zona e439 SUR:200:1:11.71']);
  assert.deepEqual(v('municipio'), ['Huacareta:200:1:11.71', 'Monteagudo:1507.5:2:88.29']);
  assert.deepEqual(v('productor'), ['Juan E439 (PE-439A):1507.5:2:88.29', 'Ana E439 (PE-439B):200:1:11.71']);
});

const micro = (o: Partial<FilaMicrolote>): FilaMicrolote => ({
  ...juan, microlote_id: 'm', codigo: 'ML', boleta_numero: 0, fecha: HOY, calibre: null, kg: 0, estado: 'liberado', requiere_laboratorio: false, ubicacion: null,
  destino: null, aflatoxina_ppb: null, aflatoxina_b1_ppb: null, limite_ppb: null, dictamen: null, resultado_fecha: null, laboratorio: null, certificado: null,
  resultados: 0, muestra: 1, ...o,
});
const MICROLOTES: FilaMicrolote[] = [
  micro({ microlote_id: 'm1', codigo: 'ML-943901-1', boleta_numero: 943901, calibre: 'C1', kg: 300 }),
  micro({ microlote_id: 'm2', codigo: 'ML-943901-2', boleta_numero: 943901, calibre: 'C2', kg: 208.5, estado: 'retenido', requiere_laboratorio: true, ubicacion: 'Pila 3',
    destino: 'Destino E439', aflatoxina_ppb: 25, limite_ppb: 10, dictamen: 'fuera_limite', resultados: 1 }),
  micro({ microlote_id: 'm3', codigo: 'ML-943902-1', boleta_numero: 943902, fecha: ayer, calibre: 'C1', kg: 999, estado: 'pendiente_laboratorio', requiere_laboratorio: true }),
  micro({ microlote_id: 'm4', codigo: 'ML-943903-1', boleta_numero: 943903, fecha: '2026-12-03', ...ana, calibre: 'C2', kg: 150 }),
  micro({ microlote_id: 'm5', codigo: 'ML-943903-2', boleta_numero: 943903, fecha: '2026-12-03', ...ana, calibre: 'C1', kg: 50, estado: 'anulado' }),
];

test('kg por calibre y microlotes por estado (los anulados aparte)', () => {
  assert.deepEqual(kgPorCalibre(MICROLOTES), [
    { calibre: 'C1', microlotes: 2, kg: 1299, pct: 78.37 }, // (300 + 999) ÷ 1.657,5 = 78,371…
    { calibre: 'C2', microlotes: 2, kg: 358.5, pct: 21.63 },
  ]);
  assert.deepEqual(kgPorCalibre([{ calibre: null, kg: 10, estado: 'liberado' }]), [{ calibre: 'Sin calibre', microlotes: 1, kg: 10, pct: 100 }]);
  assert.deepEqual(microlotesPorEstado(MICROLOTES), [
    { estado: 'pendiente_laboratorio', microlotes: 1, kg: 999 }, { estado: 'retenido', microlotes: 1, kg: 208.5 },
    { estado: 'liberado', microlotes: 2, kg: 450 }, { estado: 'anulado', microlotes: 1, kg: 50 },
  ]);
});

// ---------------------------------------------------------------------------
// Calidad promedio
// ---------------------------------------------------------------------------
const valor = (o: Partial<FilaCalidad>): FilaCalidad => ({
  ...juan, boleta_id: 'b1', boleta_numero: 943901, fecha: HOY, microlote_id: null, microlote: null, calibre: null, kg: 0, origen: 'boleta',
  rubro: 'humedad', nombre: 'Humedad', unidad: '%', valor: 0, orden: 1, ...o,
});
const CALIDAD: FilaCalidad[] = [
  valor({ microlote_id: 'm1', kg: 300, rubro: 'humedad', valor: 7 }), valor({ microlote_id: 'm1', kg: 300, rubro: 'dano_mayor', nombre: 'Daño mayor', valor: 10, orden: 2 }),
  valor({ microlote_id: 'm2', kg: 208.5, origen: 'microlote', rubro: 'humedad', valor: 9 }),
  valor({ microlote_id: 'm2', kg: 208.5, origen: 'microlote', rubro: 'dano_mayor', nombre: 'Daño mayor', valor: 4, orden: 2 }),
  valor({ ...ana, boleta_id: 'b3', microlote_id: 'm4', kg: 150, rubro: 'humedad', valor: 6 }),
  valor({ ...ana, boleta_id: 'b3', microlote_id: 'm4', kg: 150, rubro: 'dano_mayor', nombre: 'Daño mayor', valor: 2, orden: 2 }),
];

test('calidad promedio ponderada por kg, por productor, por zona y total', () => {
  const p = calidadPromedio(CALIDAD, 'productor');
  assert.deepEqual(p.rubros.map((r) => r.rubro), ['humedad', 'dano_mayor']);
  // Juan: humedad (300 × 7 + 208,5 × 9) ÷ 508,5 = 3.976,5 ÷ 508,5 = 7,82; daño mayor (3.000 + 834) ÷ 508,5 = 7,54.
  assert.deepEqual(p.grupos.map((g) => [g.etiqueta, g.muestras, g.kg, g.valores.humedad, g.valores.dano_mayor]), [
    ['Ana E439 (PE-439B)', 1, 150, 6, 2],
    ['Juan E439 (PE-439A)', 2, 508.5, 7.82, 7.54],
  ]);
  // Total: (2.100 + 1.876,5 + 900) ÷ 658,5 = 7,41; (3.000 + 834 + 300) ÷ 658,5 = 6,28.
  assert.deepEqual([p.total.muestras, p.total.kg, p.total.valores.humedad, p.total.valores.dano_mayor], [3, 658.5, 7.41, 6.28]);
  const z = calidadPromedio(CALIDAD, 'zona');
  assert.deepEqual(z.grupos.map((g) => g.etiqueta), ['Zona E439 Norte', 'zona e439 SUR']);
  // Un rubro que falta en una parte no la cuenta en sus kg.
  const sinDano = calidadPromedio(CALIDAD.filter((x) => !(x.microlote_id === 'm4' && x.rubro === 'dano_mayor')), 'zona');
  assert.equal(sinDano.grupos.find((g) => g.etiqueta === 'zona e439 SUR')!.valores.dano_mayor, null);
});

// ---------------------------------------------------------------------------
// Liquidaciones
// ---------------------------------------------------------------------------
const linea = (o: Partial<FilaLiquidacion>): FilaLiquidacion => ({
  ...juan, liquidacion_id: 'l1', numero: 943901, fecha: HOY, estado: 'aprobada', documento: '439001', moneda: 'USD', tipo_cambio: 6.96, tipo_cambio_fuente: 'manual',
  total: 300, aprobado_en: '2026-11-23T15:00:00+00:00', anulada_motivo: null, avisos: 0, orden: 1, microlote: 'ML-943901-1', boleta_numero: 943901,
  boleta_fecha: HOY, kg: 300, estado_microlote: 'liberado', clase_declarada: 'C1', clase_liquidada: 'C1', reclasificacion: 'conforme', conteo: 40,
  precio_kg: 1.1, precio_moneda: 'USD', pactado: false, tramos: 1, valores: { humedad: 7, dano_mayor: 10 },
  descuentos: [{ regla: 'dano_mayor', nombre: 'Daño mayor', rubro: 'dano_mayor', valor: 10, umbral: 8, monto_kg: 0.1, moneda: 'USD', aplica: true }],
  importe_bruto: 330, importe: 300, ...o,
});
const LIQ: FilaLiquidacion[] = [
  linea({}),
  linea({ ...ana, liquidacion_id: 'l2', numero: 943902, estado: 'en_revision', documento: '439002', moneda: 'BOB', microlote: 'ML-943903-1', boleta_numero: 943903,
    kg: 150, clase_declarada: 'C2', clase_liquidada: 'C2', conteo: null, precio_kg: 6.96, precio_moneda: 'BOB', valores: { humedad: 6, dano_mayor: 2 }, descuentos: [],
    importe_bruto: 1044, importe: 1044, aprobado_en: null }),
  linea({ ...ana, liquidacion_id: 'l3', numero: 943903, estado: 'anulada', microlote: 'ML-943903-1', kg: 150, valores: {}, descuentos: [], importe_bruto: 50, importe: 50,
    aprobado_en: null, anulada_motivo: 'Prueba 439 anulada', precio_kg: null, tramos: 0 }),
];

test('liquidaciones por estado y moneda (suma de las líneas)', () => {
  assert.deepEqual(totalesLiquidaciones(LIQ), [
    { estado: 'en_revision', moneda: 'BOB', liquidaciones: 1, kg: 150, bruto: 1044, importe: 1044 },
    { estado: 'aprobada', moneda: 'USD', liquidaciones: 1, kg: 300, bruto: 330, importe: 300 },
    { estado: 'anulada', moneda: 'USD', liquidaciones: 1, kg: 150, bruto: 50, importe: 50 },
  ]);
  assert.deepEqual(columnasLiquidacion(LIQ), { rubros: ['humedad', 'dano_mayor'], descuentos: [{ regla: 'dano_mayor', nombre: 'Daño mayor' }] });
  assert.equal(descuentoKgLinea(LIQ[0]!), 0.1);
  assert.equal(descuentoKgLinea({ descuentos: [{ ...LIQ[0]!.descuentos[0]!, aplica: false }] }), 0);
});

test('los numeric de la base llegan como texto: se pasan a números', () => {
  const [l] = normalizarFilas<FilaLiquidacion>('liquidaciones', [{
    ...linea({}), kg: '300.00', importe: '300.00', importe_bruto: '330.00', precio_kg: null, conteo: '40', valores: { humedad: '7.000', x: null },
    descuentos: [{ regla: 'dano_mayor', nombre: 'Daño mayor', rubro: 'dano_mayor', valor: '10', umbral: '8', monto_kg: '0.1', moneda: 'USD', aplica: true }],
  }]);
  assert.equal(l!.kg, 300);
  assert.equal(l!.importe_bruto, 330);
  assert.equal(l!.precio_kg, null);
  assert.equal(l!.conteo, 40);
  assert.deepEqual(l!.valores, { humedad: 7 });
  assert.equal(l!.descuentos[0]!.monto_kg, 0.1);
});

// ---------------------------------------------------------------------------
// Pagos y saldos
// ---------------------------------------------------------------------------
const pago = (o: Partial<FilaPago>): FilaPago => ({
  ...juan, pago_id: 'p', numero: 0, tipo: 'pago', fecha: HOY, moneda: 'USD', monto_cts: 0, medio: 'efectivo', referencia: null, tipo_cambio: null,
  aplicado_cts: 0, disponible_cts: 0, liquidaciones: null, anulado: false, anulado_motivo: null, observaciones: null, ...o,
});
const PAGOS: FilaPago[] = [
  pago({ pago_id: 'p3', numero: 943903, ...ana, fecha: '2026-12-11', monto_cts: 5000, medio: 'cheque', referencia: 'CH-E439', anulado: true }),
  pago({ pago_id: 'p1', numero: 943901, fecha: ayer, monto_cts: 10000, medio: 'transferencia', referencia: 'TRF-E439-1', aplicado_cts: 10000, liquidaciones: 'L-943901' }),
  pago({ pago_id: 'p2', numero: 943902, tipo: 'anticipo', moneda: 'BOB', monto_cts: 69600, disponible_cts: 69600 }),
];

test('pagos vigentes por medio y moneda (el anulado no suma)', () => {
  assert.deepEqual(pagosPorMedio(PAGOS), [
    { medio: 'efectivo', moneda: 'BOB', pagos: 0, anticipos: 1, montoCts: 69600, aplicadoCts: 0, disponibleCts: 69600 },
    { medio: 'transferencia', moneda: 'USD', pagos: 1, anticipos: 0, montoCts: 10000, aplicadoCts: 10000, disponibleCts: 0 },
  ]);
});

test('tramos de antigüedad y vencimiento de la semana', () => {
  assert.deepEqual([0, 15, 16, 30, 31, 60, 61, 90, 91, 400].map(tramoAntiguedad), ['0-15', '0-15', '16-30', '16-30', '31-60', '31-60', '61-90', '61-90', '90+', '90+']);
  // dias_vencida = hoy − vence_el.
  assert.deepEqual([null, 5, 1, 0, -6, -7].map(vencimiento), ['sin_plazo', 'vencida', 'vencida', 'vence_semana', 'vence_semana', 'por_vencer']);
});

const saldo = (o: Partial<FilaSaldo>): FilaSaldo => ({
  ...juan, tipo: 'cuenta', id: 'c', numero: 0, fecha: HOY, aprobada: null, vence_el: null, moneda: 'USD', monto_cts: 0, saldo_cts: 0, dias_antiguedad: 0,
  dias_vencida: null, avisos: null, ...o,
});
const SALDOS: FilaSaldo[] = [
  // La de la prueba 439: L-943901 debe 200,00 USD, aprobada hace 20 días, vencida hace 5.
  saldo({ id: 'k1', numero: 943901, aprobada: '2026-11-23', vence_el: '2026-12-08', monto_cts: 30000, saldo_cts: 20000, dias_antiguedad: 20, dias_vencida: 5 }),
  saldo({ id: 'k2', numero: 943910, monto_cts: 12345, saldo_cts: 12345, dias_antiguedad: 3, dias_vencida: -2 }), // vence en 2 días
  saldo({ ...ana, id: 'k3', numero: 943911, monto_cts: 50000, saldo_cts: 50000, dias_antiguedad: 95, dias_vencida: -10 }),
  saldo({ id: 'k4', numero: 943912, moneda: 'BOB', monto_cts: 7000, saldo_cts: 7000, dias_antiguedad: 40 }), // sin plazo
  saldo({ tipo: 'a_favor', id: 'p2', numero: 943902, moneda: 'BOB', monto_cts: 69600, saldo_cts: 69600 }),
];

test('saldos a pagar por moneda: antigüedad, vencido, vence esta semana y a favor', () => {
  const [bob, usd] = antiguedadSaldos(SALDOS);
  assert.equal(usd!.moneda, 'USD');
  assert.deepEqual(usd!.tramos.map((t) => `${t.id}:${t.cuentas}:${t.saldoCts}`), ['0-15:1:12345', '16-30:1:20000', '31-60:0:0', '61-90:0:0', '90+:1:50000']);
  assert.deepEqual([usd!.porPagarCts, usd!.aFavorCts, usd!.netoCts, usd!.vencidoCts, usd!.vencidas, usd!.venceSemanaCts, usd!.vencenSemana], [82345, 0, 82345, 20000, 1, 12345, 1]);
  assert.deepEqual([bob!.porPagarCts, bob!.aFavorCts, bob!.netoCts, bob!.vencidas], [7000, 69600, -62600, 0]);
  assert.deepEqual(saldosPorProductor(SALDOS).map((x) => `${x.codigo}/${x.moneda}:${x.porPagarCts}:${x.aFavorCts}:${x.netoCts}:${x.vencidoCts}:${x.venceSemanaCts}:${x.masAntigua}`), [
    'PE-439A/USD:32345:0:32345:20000:12345:20',
    'PE-439B/USD:50000:0:50000:0:0:95',
    'PE-439A/BOB:7000:69600:-62600:0:0:40',
  ]);
});

test('tablero: el jsonb de la base con números y solo las partes que llegan', () => {
  assert.deepEqual(leerTablero({ pagos: { saldos: [{ moneda: 'USD', por_pagar_cts: '20000', a_favor_cts: 0, vencidas: 1, vencen_semana: 0 }] } }),
    { pagos: { saldos: [{ moneda: 'USD', por_pagar_cts: 20000, a_favor_cts: 0, vencidas: 1, vencen_semana: 0 }] } });
  assert.deepEqual(leerTablero({ recepcion: { kg_hoy: '508.5', boletas_hoy: 1 } }), { recepcion: { kg_hoy: 508.5, boletas_hoy: 1 } });
  assert.deepEqual(leerTablero(null), {});
});

// ---------------------------------------------------------------------------
// Excel y CSV
// ---------------------------------------------------------------------------
const filtros = (o: Partial<FiltrosAcopio>): FiltrosAcopio => ({ reporte: 'recepcion', desde: '2026-11-14', hasta: HOY, productor: null, zona: null, calibre: null, agrupar: 'dia', ...o });
const CTX = { empresa: 'Reynales', filtros: 'Del 14/11/2026 al 13/12/2026', emitido: 'Emitido hoy por Prueba' };

test('Excel del acopio por período: Resumen (con total), Por calibre y Boletas', () => {
  const { hojas, csv } = hojasReporte({ reporte: 'recepcion', filas: BOLETAS, microlotes: MICROLOTES }, filtros({ agrupar: 'zona' }), CTX);
  assert.deepEqual(hojas.map((h) => h.nombre), ['Resumen', 'Por calibre', 'Boletas']);
  assert.equal(csv, hojas[2]);
  assert.deepEqual(hojas[0]!.titulo, ['Reynales · Acopio por período · Por comunidad o zona', CTX.filtros, CTX.emitido]);
  assert.deepEqual(hojas[0]!.encabezado, ['Comunidad o zona', 'Boletas', 'Productores', 'Sacos', 'Neto (kg)', '% del neto']);
  assert.deepEqual(hojas[0]!.filas.at(-1), ['Total', 3, 2, 34, 1707.5, 100]);
  assert.equal(hojas[2]!.filas.length, 4);
  assert.equal(hojas[2]!.filas.find((f) => f[1] === 943904)!.at(-1), 'Anulada');
  for (const h of hojas) {
    assert.ok(h.nombre.length <= 31 && !/[:\\/?*[\]]/.test(h.nombre), h.nombre);
    assert.ok(h.filas.every((f) => f.length === h.encabezado.length), `${h.nombre}: cada fila con todas sus columnas`);
    assert.equal(h.anchos?.length, h.encabezado.length, `${h.nombre}: un ancho por columna`);
  }
});

test('Excel de liquidaciones: columnas del libro (peso líquido, % de cada rubro, P/U, descuentos, importe, T.C., estado)', () => {
  const { hojas } = hojasReporte({ reporte: 'liquidaciones', filas: LIQ }, filtros({ reporte: 'liquidaciones' }), CTX);
  assert.deepEqual(hojas.map((h) => h.nombre), ['Liquidaciones', 'Totales']);
  const h = hojas[0]!;
  assert.deepEqual(h.encabezado, ['Fecha', 'Liquidación', 'Estado', 'Productor', 'Código', 'CI o NIT', 'Comunidad o zona', 'Municipio', 'Boleta', 'Fecha boleta',
    'Microlote', 'Calibre declarado', 'Calibre liquidado', 'Reclasificación', 'Conteo', 'Peso líq. (kg)', '% Humedad', '% Daño mayor', 'P/U', 'Moneda P/U',
    'Desc. Daño mayor (por kg)', 'Total desc. (por kg)', 'Importe bruto', 'Descuentos', 'Importe', 'Moneda', 'T.C.', 'Aprobada', 'Motivo de anulación']);
  const col = (n: string) => h.encabezado.indexOf(n);
  const l1 = h.filas[0]!;
  assert.deepEqual([l1[col('Liquidación')], l1[col('Estado')], l1[col('Peso líq. (kg)')], l1[col('% Humedad')], l1[col('P/U')], l1[col('Desc. Daño mayor (por kg)')],
    l1[col('Importe bruto')], l1[col('Descuentos')], l1[col('Importe')], l1[col('Moneda')], l1[col('T.C.')], l1[col('Aprobada')]],
  ['L-943901', 'Aprobada', 300, 7, 1.1, 0.1, 330, 30, 300, 'USD', 6.96, '23/11/2026']);
  assert.equal(h.filas[1]![col('Moneda')], 'Bs');
  assert.equal(h.filas[2]![col('Motivo de anulación')], 'Prueba 439 anulada');
  assert.deepEqual(hojas[1]!.filas.map((f) => f.join('|')), ['En revisión|Bs|1|150|1044|1044', 'Aprobada|USD|1|300|330|300', 'Anulada|USD|1|150|50|50']);
});

test('Excel de saldos y pagos: montos en la moneda (no en centavos)', () => {
  const s = hojasReporte({ reporte: 'saldos', filas: SALDOS }, filtros({ reporte: 'saldos' }), CTX);
  assert.deepEqual(s.hojas.map((h) => h.nombre), ['Por productor', 'Antigüedad', 'Detalle']);
  assert.deepEqual(s.hojas[0]!.filas[0], ['Juan E439', 'PE-439A', 'Zona E439 Norte', 'USD', 2, 323.45, 0, 323.45, 200, 123.45, 20]);
  assert.deepEqual(s.hojas[2]!.filas[0]!.slice(3, 13), ['Por pagar', 'L-943901', '13/12/2026', '23/11/2026', '08/12/2026', 'USD', 300, 200, 20, 'Vencida']);
  const p = hojasReporte({ reporte: 'pagos', filas: PAGOS }, filtros({ reporte: 'pagos' }), CTX);
  assert.deepEqual(p.hojas[0]!.filas, [['Efectivo', 'Bs', 0, 1, 696, 0, 696], ['Transferencia', 'USD', 1, 0, 100, 100, 0]]);
  assert.equal(p.hojas[1]!.filas[0]!.at(-3), 'Anulado');
});

test('CSV: BOM, «;», decimales con coma, CRLF y sin fórmulas', () => {
  const texto = csvDeHoja({ nombre: 'X', titulo: ['Título; con punto y coma'], encabezado: ['Productor', 'Kg', 'Válida'], filas: [['=HIPERVINCULO("x")', 1707.5, true], ['Ana', null, false]] });
  assert.ok(texto.startsWith('﻿'));
  assert.equal(texto.slice(1), '"Título; con punto y coma"\r\n\r\nProductor;Kg;Válida\r\n"\'=HIPERVINCULO(""x"")";1707,5;Sí\r\nAna;;No\r\n');
  assert.equal(nombreArchivo(filtros({ reporte: 'liquidaciones' }), HOY), 'acopio-liquidaciones-2026-11-14-a-2026-12-13');
  assert.equal(nombreArchivo(filtros({ reporte: 'saldos' }), HOY), 'acopio-saldos-2026-12-13');
  assert.equal(textoFiltrosAcopio(filtros({ reporte: 'microlotes', zona: 'Norte' }), { productor: 'Juan E439', calibre: 'C2' }),
    'Del 14/11/2026 al 13/12/2026 · Productor: Juan E439 · Comunidad o zona: Norte · Calibre: C2');
  assert.equal(textoFiltrosAcopio(filtros({ reporte: 'saldos' }), { calibre: 'C2' }), 'Saldos a hoy');
});
