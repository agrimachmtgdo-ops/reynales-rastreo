import { test } from 'node:test';
import assert from 'node:assert/strict';
import { permisosDe, type Modulo } from '../src/lib/perfiles.ts';
import { accionesPermitidas, permisosAcopio, reportesPermitidos } from '../src/lib/acopioPermisos.ts';
import {
  columnasLiquidacion, consultaFiltros, descuentosKgPorMoneda, kgDescontadosLinea, fechaValida, leerFiltrosAcopio, leerResumen, leerTablero, lunesDeFecha, mensajeErrorReporte,
  normalizarFilas, vencimiento, type FilaCalidad, type FilaLiquidacion, type FilaMicrolote, type FilaPago, type FilaRecepcion,
  type FilaSaldo, type FiltrosAcopio,
} from '../src/lib/acopioReportes.ts';
import { csvDeHoja, hojasReporte, nombreArchivo, textoFiltrosAcopio } from '../src/lib/acopioReportesHojas.ts';
import { escaparXml } from '../src/lib/textoXml.ts';

// Fase 1 · E · Reportes del acopio. Las agrupaciones, promedios y totales los calcula la base (resumen_reporte_acopio) y
// los prueba supabase/tests/439_acopio_reportes_encendido.sql con cuentas hechas a mano; aquí, con los mismos datos
// (productores «E439», hoy = 2026-12-13), los filtros, la tabla de permisos y la forma del Excel y del CSV.

const HOY = '2026-12-13'; // domingo
const ayer = '2026-12-12';
const juan = { proveedor_id: 'p-juan', productor: 'Juan E439', codigo_productor: 'PE-439A', zona: 'Zona E439 Norte', municipio: 'Monteagudo' };
const ana = { proveedor_id: 'p-ana', productor: 'Ana E439', codigo_productor: 'PE-439B', zona: ' zona e439  SUR ', municipio: 'Huacareta' };

// ---------------------------------------------------------------------------
// Permisos: la misma tabla que acopio_permisos() en la base (prueba 439) y docs/ACOPIO.md.
// ---------------------------------------------------------------------------
const TODOS = 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,configura,corrige_calidad_liberada,decide_microlotes,libera_fuera_limite,prepara_liquidaciones,registra_boletas,registra_calidad,registra_pagos,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos';
const TABLA: [string[], string][] = [
  [['administrador'], TODOS],
  [['gerencia'], 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,corrige_calidad_liberada,decide_microlotes,prepara_liquidaciones,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos'],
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

test('filtros: una fecha que no existe (31 de febrero) no se acepta: vuelve a la de por defecto', () => {
  assert.equal(fechaValida('2026-02-28'), true);
  assert.equal(fechaValida('2026-02-31'), false);
  assert.equal(fechaValida('2026-13-01'), false);
  assert.equal(fechaValida('2026-1-01'), false);
  const f = leerFiltrosAcopio({ desde: '2026-02-31', hasta: '2026-11-31' }, HOY, ['recepcion']);
  assert.equal(f.hasta, HOY);
  assert.equal(f.desde, '2026-11-14');
});

test('semana de lunes a domingo', () => {
  assert.equal(lunesDeFecha('2026-12-13'), '2026-12-07'); // domingo
  assert.equal(lunesDeFecha('2026-12-07'), '2026-12-07'); // lunes
  assert.equal(lunesDeFecha('2026-12-03'), '2026-11-30'); // jueves
});

// ---------------------------------------------------------------------------
// Filas del detalle (las mismas de la prueba 439)
// ---------------------------------------------------------------------------
const boleta = (o: Partial<FilaRecepcion>): FilaRecepcion => ({
  ...juan, boleta_id: 'b', numero: 0, fecha: HOY, sacos: 0, bruto_kg: 0, tara_kg: 0, neto_kg: 0, kg_microlotes: 0, microlotes: 0, calibres: null, anulada: false, ...o,
});
const BOLETAS: FilaRecepcion[] = [
  boleta({ boleta_id: 'b3', numero: 943903, fecha: '2026-12-03', ...ana, sacos: 4, bruto_kg: 200.6, tara_kg: 0.6, neto_kg: 200, kg_microlotes: 150, microlotes: 1, calibres: 'C2' }),
  boleta({ boleta_id: 'b2', numero: 943902, fecha: ayer, sacos: 20, bruto_kg: 1002, tara_kg: 3, neto_kg: 999, kg_microlotes: 999, microlotes: 1, calibres: 'C1' }),
  boleta({ boleta_id: 'b4', numero: 943904, fecha: ayer, ...ana, sacos: 2, bruto_kg: 100.3, tara_kg: 0.3, neto_kg: 100, anulada: true }),
  boleta({ boleta_id: 'b1', numero: 943901, fecha: HOY, sacos: 10, bruto_kg: 510, tara_kg: 1.5, neto_kg: 508.5, kg_microlotes: 508.5, microlotes: 2, calibres: 'C1, C2' }),
];
// Resumen de la base agrupado por zona (prueba 439: Norte 1.507,5; Sur 200).
const RESUMEN_RECEPCION = {
  total_filas: 4, base_kg: 'neto',
  totales: { boletas: 3, anuladas: 1, productores: 2, sacos: 34, bruto_kg: 1712.6, tara_kg: 5.1, neto_kg: 1707.5, kg: 1707.5 },
  grupos: [
    { clave: 'zona e439 norte', etiqueta: 'Zona E439 Norte', boletas: 2, productores: 1, sacos: 30, kg: 1507.5, pct: 88.29 },
    { clave: 'zona e439 sur', etiqueta: 'zona e439 SUR', boletas: 1, productores: 1, sacos: 4, kg: 200, pct: 11.71 },
  ],
  por_calibre: [{ calibre: 'C1', microlotes: 2, kg: 1299, pct: 78.37 }, { calibre: 'C2', microlotes: 2, kg: 358.5, pct: 21.63 }],
  filas: [],
};

const micro = (o: Partial<FilaMicrolote>): FilaMicrolote => ({
  ...juan, microlote_id: 'm', codigo: 'ML', boleta_numero: 0, fecha: HOY, calibre: null, kg: 0, estado: 'liberado', requiere_laboratorio: false, ubicacion: null,
  destino: null, aflatoxina_ppb: null, aflatoxina_b1_ppb: null, limite_ppb: null, dictamen: null, resultado_fecha: null, laboratorio: null, certificado: null,
  resultados: 0, muestra: 1, ...o,
});
const RETENIDO = micro({ microlote_id: 'm2', codigo: 'ML-943901-2', boleta_numero: 943901, calibre: 'C2', kg: 208.5, estado: 'retenido', requiere_laboratorio: true,
  ubicacion: 'Pila 3', destino: 'Destino E439', aflatoxina_ppb: 25, limite_ppb: 10, dictamen: 'fuera_limite', resultados: 1 });
const MICROLOTES: FilaMicrolote[] = [
  micro({ microlote_id: 'm1', codigo: 'ML-943901-1', boleta_numero: 943901, calibre: 'C1', kg: 300 }),
  RETENIDO,
  micro({ microlote_id: 'm3', codigo: 'ML-943902-1', boleta_numero: 943902, fecha: ayer, calibre: 'C1', kg: 999, estado: 'pendiente_laboratorio', requiere_laboratorio: true }),
];
const RESUMEN_MICROLOTES = {
  total_filas: 3, total_retenidos: 1, retenidos: [RETENIDO],
  por_estado: [{ estado: 'pendiente_laboratorio', microlotes: 1, kg: 999 }, { estado: 'retenido', microlotes: 1, kg: 208.5 }, { estado: 'liberado', microlotes: 1, kg: 300 }],
};

const valor = (o: Partial<FilaCalidad>): FilaCalidad => ({
  ...juan, boleta_id: 'b1', boleta_numero: 943901, fecha: HOY, microlote_id: null, microlote: null, analisis_id: 'a1', calibre: null, kg: 0, origen: 'boleta',
  rubro: 'humedad', nombre: 'Humedad', unidad: '%', valor: 0, orden: 1, ...o,
});
const CALIDAD: FilaCalidad[] = [
  valor({ microlote_id: 'm1', kg: 300, rubro: 'humedad', valor: 7 }), valor({ microlote_id: 'm1', kg: 300, rubro: 'dano_mayor', nombre: 'Daño mayor', valor: 10, orden: 2 }),
  valor({ microlote_id: 'm2', analisis_id: 'a2', kg: 208.5, origen: 'microlote', rubro: 'humedad', valor: 9 }),
  valor({ microlote_id: 'm2', analisis_id: 'a2', kg: 208.5, origen: 'microlote', rubro: 'dano_mayor', nombre: 'Daño mayor', valor: 4, orden: 2 }),
];
const RESUMEN_CALIDAD = {
  total_filas: 4,
  rubros: [{ rubro: 'humedad', nombre: 'Humedad', unidad: '%', orden: 1 }, { rubro: 'dano_mayor', nombre: 'Daño mayor', unidad: '%', orden: 2 }],
  por_productor: [{ clave: 'p-juan', etiqueta: 'Juan E439 (PE-439A)', analisis: 2, kg: 508.5, valores: { humedad: 7.82, dano_mayor: 7.54 } }],
  por_zona: [{ clave: 'zona e439 norte', etiqueta: 'Zona E439 Norte', analisis: 2, kg: 508.5, valores: { humedad: 7.82 } }],
  total: { clave: '', etiqueta: 'Total', analisis: 2, kg: 508.5, valores: { humedad: 7.82, dano_mayor: 7.54 } },
};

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
const RESUMEN_LIQ = {
  total_filas: 3,
  totales: [
    { estado: 'en_revision', moneda: 'BOB', liquidaciones: 1, kg: 150, bruto: 1044, importe: 1044 },
    { estado: 'aprobada', moneda: 'USD', liquidaciones: 1, kg: 300, bruto: 330, importe: 300 },
    { estado: 'anulada', moneda: 'USD', liquidaciones: 1, kg: 150, bruto: 50, importe: 50 },
  ],
};

const pago = (o: Partial<FilaPago>): FilaPago => ({
  ...juan, pago_id: 'p', numero: 0, tipo: 'pago', fecha: HOY, moneda: 'USD', monto_cts: 0, medio: 'efectivo', referencia: null, tipo_cambio: null,
  aplicado_cts: 0, disponible_cts: 0, liquidaciones: null, anulado: false, anulado_motivo: null, observaciones: null, ...o,
});
const PAGOS: FilaPago[] = [
  pago({ pago_id: 'p3', numero: 943903, ...ana, fecha: '2026-12-11', monto_cts: 5000, medio: 'cheque', referencia: 'CH-E439', anulado: true }),
  pago({ pago_id: 'p1', numero: 943901, fecha: ayer, monto_cts: 10000, medio: 'transferencia', referencia: 'TRF-E439-1', aplicado_cts: 10000, liquidaciones: 'L-943901' }),
  pago({ pago_id: 'p2', numero: 943902, tipo: 'anticipo', moneda: 'BOB', monto_cts: 69600, disponible_cts: 69600 }),
];
const RESUMEN_PAGOS = {
  total_filas: 3,
  por_medio: [
    { medio: 'efectivo', moneda: 'BOB', pagos: 0, anticipos: 1, monto_cts: 69600, aplicado_cts: 0, disponible_cts: 69600 },
    { medio: 'transferencia', moneda: 'USD', pagos: 1, anticipos: 0, monto_cts: 10000, aplicado_cts: 10000, disponible_cts: 0 },
  ],
};

const saldo = (o: Partial<FilaSaldo>): FilaSaldo => ({
  ...juan, tipo: 'cuenta', id: 'c', numero: 0, fecha: HOY, aprobada: null, vence_el: null, moneda: 'USD', monto_cts: 0, saldo_cts: 0, dias_antiguedad: 0,
  dias_vencida: null, avisos: null, ...o,
});
const SALDOS: FilaSaldo[] = [
  // L-943901 debe 200,00 USD, aprobada hace 20 días, vencida hace 5; el anticipo de 696,00 Bs a favor.
  saldo({ id: 'k1', numero: 943901, aprobada: '2026-11-23', vence_el: '2026-12-08', monto_cts: 30000, saldo_cts: 20000, dias_antiguedad: 20, dias_vencida: 5 }),
  saldo({ tipo: 'a_favor', id: 'p2', numero: 943902, moneda: 'BOB', monto_cts: 69600, saldo_cts: 69600 }),
];
const tramos = (t: Record<string, [number, number]>) => ['0-15', '16-30', '31-60', '61-90', '90+'].map((id) => ({ id, cuentas: t[id]?.[0] ?? 0, saldo_cts: t[id]?.[1] ?? 0 }));
const RESUMEN_SALDOS = {
  total_filas: 2,
  por_moneda: [
    { moneda: 'BOB', tramos: tramos({}), por_pagar_cts: 0, a_favor_cts: 69600, neto_cts: -69600, vencido_cts: 0, vence_semana_cts: 0, vencidas: 0, vencen_semana: 0 },
    { moneda: 'USD', tramos: tramos({ '16-30': [1, 20000] }), por_pagar_cts: 20000, a_favor_cts: 0, neto_cts: 20000, vencido_cts: 20000, vence_semana_cts: 0, vencidas: 1, vencen_semana: 0 },
  ],
  por_productor: [
    { proveedor_id: 'p-juan', productor: 'Juan E439', codigo: 'PE-439A', zona: 'Zona E439 Norte', moneda: 'USD', cuentas: 1, por_pagar_cts: 20000, a_favor_cts: 0,
      neto_cts: 20000, vencido_cts: 20000, vence_semana_cts: 0, mas_antigua: 20 },
    { proveedor_id: 'p-juan', productor: 'Juan E439', codigo: 'PE-439A', zona: 'Zona E439 Norte', moneda: 'BOB', cuentas: 0, por_pagar_cts: 0, a_favor_cts: 69600,
      neto_cts: -69600, vencido_cts: 0, vence_semana_cts: 0, mas_antigua: null },
  ],
};

test('vencimiento de la semana (igual que acopio_vencimiento() en la base)', () => {
  // dias_vencida = hoy − vence_el.
  assert.deepEqual([null, 5, 1, 0, -6, -7].map(vencimiento), ['sin_plazo', 'vencida', 'vencida', 'vence_semana', 'vence_semana', 'por_vencer']);
});

test('resumen de la base: en la pantalla trae las primeras filas y cuántas son; para el Excel, el detalle completo', () => {
  const pantalla = leerResumen('recepcion', { ...RESUMEN_RECEPCION, total_filas: 4, filas: [{ ...BOLETAS[0], neto_kg: '200.0', sacos: '4' }] });
  assert.equal(pantalla.completo, false);
  assert.equal(pantalla.totalFilas, 4);
  assert.equal(pantalla.filas.length, 1);
  assert.equal((pantalla.filas[0] as FilaRecepcion).neto_kg, 200);
  const excel = leerResumen('recepcion', RESUMEN_RECEPCION, BOLETAS);
  assert.equal(excel.completo, true);
  assert.equal(excel.totalFilas, 4);
  // Sin datos de la base (o con partes vacías), listas vacías y totales en cero.
  const vacio = leerResumen('saldos', null);
  assert.deepEqual([vacio.totalFilas, vacio.filas.length, vacio.reporte === 'saldos' && vacio.resumen.por_moneda.length], [0, 0, 0]);
});

test('los numeric de la base que llegan como texto se pasan a números', () => {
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

test('errores de los reportes en palabras, sin el mensaje de la base', () => {
  assert.match(mensajeErrorReporte({ code: '54000', message: 'El reporte tiene más de 100.000 filas' } as never), /acote el período/);
  assert.match(mensajeErrorReporte({ code: '42501' }), /no está entre los que usted ve/);
  const otro = mensajeErrorReporte({ code: 'XX000', message: 'relation "x" does not exist' } as never);
  assert.equal(otro, 'No se pudo leer el reporte. Vuelva a intentarlo.');
  assert.equal(mensajeErrorReporte(null), '');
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
const formaDeHojas = (hojas: ReturnType<typeof hojasReporte>['hojas']) => {
  for (const h of hojas) {
    assert.ok(h.nombre.length <= 31 && !/[:\\/?*[\]]/.test(h.nombre), h.nombre);
    assert.ok(h.filas.every((f) => f.length === h.encabezado.length), `${h.nombre}: cada fila con todas sus columnas`);
    assert.equal(h.anchos?.length, h.encabezado.length, `${h.nombre}: un ancho por columna`);
  }
};

test('Excel del acopio por período: Resumen (con total, del resumen de la base), Por calibre y Boletas', () => {
  const { hojas, csv } = hojasReporte(leerResumen('recepcion', RESUMEN_RECEPCION, BOLETAS), filtros({ agrupar: 'zona' }), CTX);
  assert.deepEqual(hojas.map((h) => h.nombre), ['Resumen', 'Por calibre', 'Boletas']);
  assert.equal(csv, hojas[2]);
  assert.deepEqual(hojas[0]!.titulo, ['Reynales · Acopio por período · Por comunidad o zona', CTX.filtros, CTX.emitido]);
  assert.deepEqual(hojas[0]!.encabezado, ['Comunidad o zona', 'Boletas', 'Productores', 'Sacos', 'Neto (kg)', '% del neto']);
  assert.deepEqual(hojas[0]!.filas.map((f) => f.join('|')), ['Zona E439 Norte|2|1|30|1507.5|88.29', 'zona e439 SUR|1|1|4|200|11.71', 'Total|3|2|34|1707.5|100']);
  assert.deepEqual(hojas[1]!.filas, [['C1', 2, 1299, 78.37], ['C2', 2, 358.5, 21.63]]);
  assert.equal(hojas[2]!.filas.length, 4);
  assert.equal(hojas[2]!.filas.find((f) => f[1] === 943904)!.at(-1), 'Anulada');
  formaDeHojas(hojas);
});

test('acopio por período con un calibre: se suman los kg de los microlotes de ese calibre y lo dicen las columnas', () => {
  // Prueba 439, calibre C2 de Juan: 208,5 kg de la boleta 943901 (de sus 508,5 kg netos).
  const r = { ...RESUMEN_RECEPCION, base_kg: 'microlotes', total_filas: 1,
    totales: { boletas: 1, anuladas: 0, productores: 1, sacos: 10, bruto_kg: 510, tara_kg: 1.5, neto_kg: 508.5, kg: 208.5 },
    grupos: [{ clave: HOY, etiqueta: '13/12/2026', boletas: 1, productores: 1, sacos: 10, kg: 208.5, pct: 100 }],
    por_calibre: [{ calibre: 'C2', microlotes: 1, kg: 208.5, pct: 100 }] };
  const filas = [{ ...BOLETAS[3]!, kg_microlotes: 208.5, microlotes: 1, calibres: 'C2' }];
  const { hojas } = hojasReporte(leerResumen('recepcion', r, filas), filtros({ calibre: '00000000-0000-0000-0000-00000000000a' }), CTX);
  assert.equal(hojas[0]!.titulo![0], 'Reynales · Acopio por período · Por día · kg de los microlotes del calibre');
  assert.deepEqual(hojas[0]!.encabezado.slice(4), ['Kg del calibre (microlotes)', '% de los kg']);
  assert.deepEqual(hojas[0]!.filas.at(-1), ['Total', 1, 1, 10, 208.5, 100]);
  assert.equal(hojas[2]!.encabezado[10], 'Kg del calibre');
  assert.deepEqual(hojas[2]!.filas[0]!.slice(9, 13), [508.5, 208.5, 1, 'C2']);
});

test('Excel de calidad: promedio ponderado por productor y zona, con los análisis distintos que valen', () => {
  const { hojas } = hojasReporte(leerResumen('calidad', RESUMEN_CALIDAD, CALIDAD), filtros({ reporte: 'calidad' }), CTX);
  assert.deepEqual(hojas.map((h) => h.nombre), ['Por productor', 'Por zona', 'Detalle']);
  assert.deepEqual(hojas[0]!.encabezado, ['Productor', 'Análisis', 'Kg', 'Humedad (%)', 'Daño mayor (%)']);
  assert.deepEqual(hojas[0]!.filas, [['Juan E439 (PE-439A)', 2, 508.5, 7.82, 7.54], ['Total', 2, 508.5, 7.82, 7.54]]);
  assert.deepEqual(hojas[1]!.filas[0], ['Zona E439 Norte', 2, 508.5, 7.82, null]); // un rubro que falta queda vacío
  formaDeHojas(hojas);
});

test('Excel de microlotes: por estado; retenidos del detalle completo (Excel) o del resumen (pantalla)', () => {
  const excel = hojasReporte(leerResumen('microlotes', RESUMEN_MICROLOTES, MICROLOTES), filtros({ reporte: 'microlotes' }), CTX);
  assert.deepEqual(excel.hojas.map((h) => h.nombre), ['Por estado', 'Microlotes', 'Retenidos']);
  assert.deepEqual(excel.hojas[0]!.filas.map((f) => f.slice(1).join('|')), ['1|999', '1|208.5', '1|300']);
  assert.deepEqual(excel.hojas[2]!.filas.map((f) => f[2]), ['ML-943901-2']);
  // En la pantalla el detalle trae solo las primeras filas (aquí ninguna): los retenidos salen igual, del resumen.
  const pantalla = hojasReporte(leerResumen('microlotes', { ...RESUMEN_MICROLOTES, filas: [] }), filtros({ reporte: 'microlotes' }), CTX);
  assert.equal(pantalla.hojas[1]!.filas.length, 0);
  assert.deepEqual(pantalla.hojas[2]!.filas.map((f) => f[2]), ['ML-943901-2']);
  formaDeHojas(excel.hojas);
});

test('Excel de liquidaciones: columnas del libro (peso líquido, % de cada rubro, P/U, descuentos, importe, T.C., estado)', () => {
  const { hojas } = hojasReporte(leerResumen('liquidaciones', RESUMEN_LIQ, LIQ), filtros({ reporte: 'liquidaciones' }), CTX);
  assert.deepEqual(hojas.map((h) => h.nombre), ['Liquidaciones', 'Totales']);
  const h = hojas[0]!;
  assert.deepEqual(h.encabezado, ['Fecha', 'Liquidación', 'Estado', 'Productor', 'Código', 'CI o NIT', 'Comunidad o zona', 'Municipio', 'Boleta', 'Fecha boleta',
    'Microlote', 'Calibre declarado', 'Calibre liquidado', 'Reclasificación', 'Conteo', 'Peso líq. (kg)', '% Humedad', '% Daño mayor', 'P/U', 'Moneda P/U',
    'Desc. Daño mayor (USD/kg)', 'Total desc. (USD/kg)', '% descontado', 'Kg descontados', 'Kg pagados', 'Importe bruto', 'Descuentos', 'Importe', 'Moneda', 'T.C.', 'Aprobada', 'Motivo de anulación']);
  const col = (n: string) => h.encabezado.indexOf(n);
  const l1 = h.filas[0]!;
  assert.deepEqual([l1[col('Liquidación')], l1[col('Estado')], l1[col('Peso líq. (kg)')], l1[col('% Humedad')], l1[col('P/U')], l1[col('Desc. Daño mayor (USD/kg)')],
    l1[col('Total desc. (USD/kg)')], l1[col('Importe bruto')], l1[col('Descuentos')], l1[col('Importe')], l1[col('Moneda')], l1[col('T.C.')], l1[col('Aprobada')]],
  ['L-943901', 'Aprobada', 300, 7, 1.1, 0.1, 0.1, 330, 30, 300, 'USD', 6.96, '23/11/2026']);
  assert.equal(h.filas[1]![col('Moneda')], 'Bs');
  assert.equal(h.filas[2]![col('Motivo de anulación')], 'Prueba 439 anulada');
  assert.deepEqual(hojas[1]!.filas.map((f) => f.join('|')), ['En revisión|Bs|1|150|1044|1044', 'Aprobada|USD|1|300|330|300', 'Anulada|USD|1|150|50|50']);
  formaDeHojas(hojas);
});

test('descuentos en monedas distintas: una columna por descuento y moneda, y el total por kg en cada moneda (no se mezclan)', () => {
  const desc = (regla: string, nombre: string, moneda: string, monto_kg: number, aplica = true) =>
    ({ regla, nombre, rubro: regla, valor: 0, umbral: 0, monto_kg, moneda, aplica });
  const filas = [
    linea({ descuentos: [desc('dano_mayor', 'Daño mayor', 'USD', 0.1), desc('humedad', 'Humedad', 'USD', 0.05)] }),
    linea({ liquidacion_id: 'l4', numero: 943904, moneda: 'BOB', descuentos: [desc('dano_mayor', 'Daño mayor', 'BOB', 0.7), desc('humedad', 'Humedad', 'BOB', 0.3, false)] }),
  ];
  const c = columnasLiquidacion(filas);
  assert.deepEqual(c.descuentos.map((d) => d.clave), ['dano_mayor|USD', 'humedad|USD', 'dano_mayor|BOB', 'humedad|BOB']);
  assert.deepEqual(c.monedasDescuento, ['BOB', 'USD']);
  assert.deepEqual([...descuentosKgPorMoneda(filas[0]!)], [['USD', 0.15]]);
  assert.deepEqual([...descuentosKgPorMoneda(filas[1]!)], [['BOB', 0.7]]); // el que no se aplicó no suma
  const h = hojasReporte(leerResumen('liquidaciones', RESUMEN_LIQ, filas), filtros({ reporte: 'liquidaciones' }), CTX).hojas[0]!;
  const col = (n: string) => h.encabezado.indexOf(n);
  assert.deepEqual(h.encabezado.slice(col('Desc. Daño mayor (USD/kg)'), col('% descontado')),
    ['Desc. Daño mayor (USD/kg)', 'Desc. Humedad (USD/kg)', 'Desc. Daño mayor (Bs/kg)', 'Desc. Humedad (Bs/kg)', 'Total desc. (Bs/kg)', 'Total desc. (USD/kg)']);
  assert.deepEqual(h.filas[0]!.slice(col('Desc. Daño mayor (USD/kg)'), col('% descontado')), [0.1, 0.05, null, null, null, 0.15]);
  assert.deepEqual(h.filas[1]!.slice(col('Desc. Daño mayor (USD/kg)'), col('% descontado')), [null, null, 0.7, null, 0.7, null]);
  assert.deepEqual(h.filas[0]!.slice(col('% descontado'), col('Importe bruto')), [0, 0, h.filas[0]![col('Peso líq. (kg)')]]); // sin porcentaje
});

test('descuentos por porcentaje de los kg: su columna en % kg, el % descontado (tope 100) y los kg descontados y pagados', () => {
  const pct = (regla: string, nombre: string, pct_aplicado: number, aplica = true, exento = false) =>
    ({ regla, nombre, rubro: regla, valor: 4, umbral: 1, monto_kg: 0, moneda: '', aplica, forma: 'pct_kg_por_punto' as const, pct_por_punto: 1, pct_aplicado,
      kg_descontados: 0, exento });
  const filas = [
    linea({ kg: 500, descuentos: [pct('dano_mayor', 'Daño mayor', 3), pct('dano_menor', 'Daño menor', 1)] }),
    linea({ liquidacion_id: 'l5', numero: 943905, kg: 497, descuentos: [pct('dano_mayor', 'Daño mayor', 60), pct('dano_menor', 'Daño menor', 50)] }),
    linea({ liquidacion_id: 'l6', numero: 943906, kg: 100, descuentos: [pct('dano_mayor', 'Daño mayor', 0, false, true)] }),
  ];
  const c = columnasLiquidacion(filas);
  assert.deepEqual(c.descuentos.map((d) => d.clave), ['dano_mayor|%', 'dano_menor|%']); // el exento no hace columna
  assert.deepEqual(c.monedasDescuento, []);
  assert.deepEqual(kgDescontadosLinea(filas[0]!), { pct: 4, kg_descontados: 20, kg_pagados: 480 });
  assert.deepEqual(kgDescontadosLinea(filas[1]!), { pct: 100, kg_descontados: 497, kg_pagados: 0 });
  assert.deepEqual(kgDescontadosLinea({ ...filas[0]!, estado_microlote: 'rechazado' }), { pct: 0, kg_descontados: 0, kg_pagados: 0 });
  const h = hojasReporte(leerResumen('liquidaciones', RESUMEN_LIQ, filas), filtros({ reporte: 'liquidaciones' }), CTX).hojas[0]!;
  const col = (n: string) => h.encabezado.indexOf(n);
  assert.deepEqual(h.encabezado.slice(col('Desc. Daño mayor (% kg)'), col('Importe bruto')),
    ['Desc. Daño mayor (% kg)', 'Desc. Daño menor (% kg)', '% descontado', 'Kg descontados', 'Kg pagados']);
  assert.deepEqual(h.filas[0]!.slice(col('Desc. Daño mayor (% kg)'), col('Importe bruto')), [3, 1, 4, 20, 480]);
  assert.deepEqual(h.filas[2]!.slice(col('Desc. Daño mayor (% kg)'), col('Importe bruto')), [null, null, 0, 0, 100]);
});

test('Excel de saldos y pagos: montos en la moneda (no en centavos)', () => {
  const s = hojasReporte(leerResumen('saldos', RESUMEN_SALDOS, SALDOS), filtros({ reporte: 'saldos' }), CTX);
  assert.deepEqual(s.hojas.map((h) => h.nombre), ['Por productor', 'Antigüedad', 'Detalle']);
  assert.deepEqual(s.hojas[0]!.filas[0], ['Juan E439', 'PE-439A', 'Zona E439 Norte', 'USD', 1, 200, 0, 200, 200, 0, 20]);
  assert.deepEqual(s.hojas[1]!.filas.filter((f) => f[0] === 'USD').map((f) => `${f[1]}:${f[2] ?? ''}:${f[3]}`), [
    '0 a 15 días:0:0', '16 a 30 días:1:200', '31 a 60 días:0:0', '61 a 90 días:0:0', 'Más de 90 días:0:0', 'Total por pagar:1:200', 'Vencido:1:200',
    'Vence esta semana:0:0', 'A favor de la empresa (anticipos y pagos sin aplicar)::0', 'Neto a pagar::200']);
  assert.deepEqual(s.hojas[2]!.filas[0]!.slice(3, 13), ['Por pagar', 'L-943901', '13/12/2026', '23/11/2026', '08/12/2026', 'USD', 300, 200, 20, 'Vencida']);
  const p = hojasReporte(leerResumen('pagos', RESUMEN_PAGOS, PAGOS), filtros({ reporte: 'pagos' }), CTX);
  assert.deepEqual(p.hojas[0]!.filas, [['Efectivo', 'Bs', 0, 1, 696, 0, 696], ['Transferencia', 'USD', 1, 0, 100, 100, 0]]);
  assert.equal(p.hojas[1]!.filas[0]!.at(-3), 'Anulado');
  formaDeHojas([...s.hojas, ...p.hojas]);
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

test('Excel: el texto de las celdas sale sin caracteres que XML no admite', () => {
  assert.equal(escaparXml('Juan <E439> & "Ana"'), 'Juan &lt;E439&gt; &amp; &quot;Ana&quot;');
  // Controles (salvo tabulador y saltos de línea), U+FFFE/U+FFFF y mitades sueltas de pares sustitutos, fuera.
  assert.equal(escaparXml('a\u0000b\u0007c\u000Bd\u001Fe\tf\ng\rh'), 'abcde\tf\ng\rh');
  assert.equal(escaparXml('x￾y￿z'), 'xyz');
  assert.equal(escaparXml('a\uD800b\uDC00c'), 'abc');
  assert.equal(escaparXml('maní 🥜 ok'), 'maní 🥜 ok'); // un par completo se queda
});
