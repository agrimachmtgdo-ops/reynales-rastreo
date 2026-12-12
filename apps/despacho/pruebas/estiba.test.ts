import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lunesDe, montoCuadrilla, montoEstiba, repartoRelevo, resumenSemana, semanaTerminada, textoSemana, textoUnidades, unidadesEstiba, type Unidades, montoTrabajos, textoTrabajos, fechaBolivia, estadoDe, motivoNoCierra, sumaDiferencias, type CuadrillaLiquidacion, enLetras, montoEnLetras, sacosDe } from '../src/lib/estiba.ts';
import { textoAjuste, montoConTipo, topeAnticipo, anticiposVigentes, type AnticipoEstiba } from '../src/lib/estiba.ts';

test('lunes de la semana', () => {
  assert.equal(lunesDe('2026-12-02'), '2026-11-30'); // miércoles
  assert.equal(lunesDe('2026-11-30'), '2026-11-30'); // lunes
  assert.equal(lunesDe('2026-12-06'), '2026-11-30'); // domingo
});

test('texto de la semana', () => {
  assert.equal(textoSemana('2026-11-23'), '23 al 29 de noviembre');
  assert.equal(textoSemana('2026-11-30'), '30 de noviembre al 6 de diciembre');
  assert.equal(textoSemana('2026-12-28'), '28 de diciembre de 2026 al 3 de enero de 2027');
});

test('la semana se paga desde el lunes siguiente', () => {
  assert.equal(semanaTerminada('2026-11-23', '2026-11-29'), false);
  assert.equal(semanaTerminada('2026-11-23', '2026-11-30'), true);
});

test('se pagan los sacos contados; la diferencia va a la presentación con más unidades', () => {
  const lotes = [
    { presentacion: 'saco_50', unidades: 300, kg: 15000 },
    { presentacion: 'saco_50', unidades: 280, kg: 14000 },
    { presentacion: 'big_bag_1200', unidades: 2, kg: 2400 },
  ];
  assert.deepEqual(unidadesEstiba(lotes, 584), { saco_50: 582, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba(lotes, null), { saco_50: 580, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba([{ presentacion: 'granel', unidades: null, kg: 26000 }], null), { granel: 26 });
});

test('monto con tarifas; sin tarifa no hay monto', () => {
  assert.equal(montoEstiba({ saco_50: 582, big_bag_1200: 2 }, { saco_50: 0.5, big_bag_1200: 7 }), 305);
  assert.equal(montoEstiba({ granel: 26 }, { saco_50: 0.5 }), null);
  assert.equal(textoUnidades({ saco_50: 580, big_bag_1200: 1, granel: 26 }), '580 sacos de 50 kg · 1 big bag · 26 t a granel');
});

test('relevo: la primera cuadrilla se lleva sus sacos y la segunda el resto', () => {
  assert.deepEqual(repartoRelevo({ saco_50: 580 }, 320), { primera: { saco_50: 320 }, segunda: { saco_50: 260 } });
});

test('relevo con dos presentaciones: proporción de los lotes y suma exacta', () => {
  const r = repartoRelevo({ saco_50: 400, saco_40: 200 }, 301);
  assert.deepEqual(r.primera, { saco_50: 201, saco_40: 100 });
  assert.deepEqual(r.segunda, { saco_50: 199, saco_40: 100 });
});

test('relevo: el granel va entero a la segunda y el conteo se limita al total', () => {
  assert.deepEqual(repartoRelevo({ saco_50: 100, granel: 5 }, 40), { primera: { saco_50: 40 }, segunda: { saco_50: 60, granel: 5 } });
  assert.deepEqual(repartoRelevo({ saco_50: 100 }, 150), { primera: { saco_50: 100 }, segunda: {} });
  assert.deepEqual(repartoRelevo({ granel: 26 }, 0), { primera: {}, segunda: { granel: 26 } });
});

test('la cuadrilla de planta no cobra estiba', () => {
  assert.equal(montoCuadrilla({ saco_50: 320 }, { saco_50: 0.4 }, 'planta'), 0);
  assert.equal(montoCuadrilla({ saco_50: 260 }, { saco_50: 0.4 }, 'externa'), 104);
  assert.equal(montoCuadrilla({ saco_50: 260 }, {}, 'externa'), null);
});

test('cifras de la semana: relevo cuenta una vez, la planta no entra en «Pagadas» y se estima lo sin cuadrilla', () => {
  const cam = (id: string, u: Unidades) => ({ asignacion_id: id, mision_id: 'm', mision: 'MSN', placa: null, fin_carga: '2026-12-01T12:00:00Z', unidades: u });
  const r = resumenSemana(
    [
      { cuadrilla_id: 'p', nombre: 'Planta', jefe: 'E', tipo: 'planta', camiones: 1, unidades: { saco_50: 300 }, sin_tarifa: false, detalle: [cam('A', { saco_50: 300 })], total: 0 },
      { cuadrilla_id: 'v', nombre: 'Valientes', jefe: 'R', tipo: 'externa', camiones: 1, unidades: { saco_50: 300 }, sin_tarifa: false, detalle: [cam('A', { saco_50: 300 })], total: 210 },
    ],
    [cam('B', { saco_50: 580 }), cam('C', { saco_50: 600 }), cam('D', { saco_50: 600 })],
    { saco_50: 0.7 },
  );
  assert.equal(r.camiones, 4);
  assert.equal(r.unidades.saco_50, 2380);
  assert.equal(r.externas, 1);
  assert.equal(r.pagadas, 0);
  assert.equal(r.porPagar, 210);
  assert.equal(r.unidadesSinCuadrilla.saco_50, 1780);
  assert.equal(r.estimadoSinCuadrilla, 1246);
  assert.equal(resumenSemana([], [cam('B', { big_bag_1200: 2 })], { saco_50: 0.7 }).estimadoSinCuadrilla, null);
});

test('P1b: monto de trabajos adicionales (por saco y por camión; planta no cobra; sin precio = null)', () => {
  const precios = { et: 0.2, pa: 15 };
  const hechos = [{ trabajo_id: 'et', cantidad: 600 }, { trabajo_id: 'pa', cantidad: 1 }];
  assert.equal(montoTrabajos(hechos, precios), 135);
  assert.equal(montoTrabajos(hechos, precios, 'planta'), 0);
  assert.equal(montoTrabajos([{ trabajo_id: 'co', cantidad: 10 }], precios), null);
  assert.equal(montoTrabajos([], precios), 0);
});

test('P1b: texto de trabajos', () => {
  assert.equal(textoTrabajos([{ nombre: 'Etiquetado', unidad: 'saco', cantidad: 600 }, { nombre: 'Paletizado', unidad: 'camion', cantidad: 1 }]),
    'Etiquetado 600 sacos · Paletizado');
  assert.equal(textoTrabajos(undefined), '');
});

test('P1b: el estimado sin cuadrilla usa el monto de la base (tarifa del día y trabajos)', () => {
  const cam = (id: string, monto: number | null) => ({ asignacion_id: id, mision_id: 'm', mision: 'M', placa: null, fin_carga: '2026-12-01T12:00:00Z', unidades: { saco_50: 400 }, monto });
  assert.equal(resumenSemana([], [cam('A', 360), cam('B', 400)], { saco_50: 0.7 }).estimadoSinCuadrilla, 760);
  assert.equal(resumenSemana([], [cam('A', 360), cam('B', null)], { saco_50: 0.7 }).estimadoSinCuadrilla, null);
});

test('P1b: fecha de Bolivia de un cierre (UTC−4)', () => {
  assert.equal(fechaBolivia('2026-12-02T03:30:00Z'), '2026-12-01');
  assert.equal(fechaBolivia('2026-12-02T04:30:00Z'), '2026-12-02');
});

// P2: estados de la semana y condiciones para cerrar.
test('estadoDe: liquidaciones previas a P2 solo traen pagada_en', () => {
  assert.equal(estadoDe({ pagada_en: '2026-12-01T12:00:00Z' }), 'pagada');
  assert.equal(estadoDe({}), 'abierta');
  assert.equal(estadoDe({ estado: 'aprobada', pagada_en: null }), 'aprobada');
});

test('motivoNoCierra: planta, en curso, sin tarifa y lista para cerrar (los camiones sin cuadrilla no traban)', () => {
  const base: CuadrillaLiquidacion = { cuadrilla_id: 'q', nombre: 'Q', jefe: 'J', tipo: 'externa', camiones: 1, unidades: {}, sin_tarifa: false, detalle: [], estado: 'abierta' };
  assert.match(motivoNoCierra({ ...base, tipo: 'planta' }, true)!, /planta/);
  assert.match(motivoNoCierra(base, false)!, /no terminó/);
  assert.match(motivoNoCierra({ ...base, sin_tarifa: true }, true)!, /tarifa/);
  assert.match(motivoNoCierra({ ...base, estado: 'cerrada' }, true)!, /Ya está cerrada/);
  assert.equal(motivoNoCierra(base, true), null);
});

test('resumenSemana cuenta por aprobar, listas para pagar y pagadas (planta fuera)', () => {
  const q = (id: string, estado: CuadrillaLiquidacion['estado'], total: number, tipo: 'externa' | 'planta' = 'externa'): CuadrillaLiquidacion =>
    ({ cuadrilla_id: id, nombre: id, jefe: 'J', tipo, camiones: 1, unidades: {}, sin_tarifa: false, detalle: [], estado, total });
  const r = resumenSemana([q('a', 'cerrada', 100), q('b', 'aprobada', 200), q('c', 'pagada', 50), q('d', 'abierta', 10), q('p', 'cerrada', 0, 'planta')], [], {});
  assert.equal(r.porAprobar, 1);
  assert.equal(r.listas, 1);
  assert.equal(r.abiertas, 1);
  assert.equal(r.pagadas, 1);
  assert.equal(r.pagado, 50);
  assert.equal(r.porPagar, 310);
});

test('sumaDiferencias redondea a centavos', () => {
  assert.equal(sumaDiferencias({ diferencias: [{ semana_origen: '2026-11-23', placa: null, mision: null, monto: 14.006, motivo: null }, { semana_origen: '2026-11-23', placa: null, mision: null, monto: -4, motivo: null }] }), 10.01);
  assert.equal(sumaDiferencias({}), 0);
});

// P3: monto en letras para el recibo.
test('enLetras: casos del español (cien, ciento, veintiún mil, un millón)', () => {
  const casos: [number, string][] = [
    [0, 'cero'], [1, 'uno'], [16, 'dieciséis'], [21, 'veintiuno'], [31, 'treinta y uno'], [100, 'cien'], [101, 'ciento uno'],
    [852, 'ochocientos cincuenta y dos'], [1000, 'mil'], [1218, 'mil doscientos dieciocho'], [21000, 'veintiún mil'],
    [31000, 'treinta y un mil'], [100000, 'cien mil'], [1000000, 'un millón'], [2500000, 'dos millones quinientos mil'],
  ];
  for (const [n, t] of casos) assert.equal(enLetras(n), t, String(n));
});

test('montoEnLetras con centavos', () => {
  assert.equal(montoEnLetras(852), 'ochocientos cincuenta y dos 00/100 bolivianos');
  assert.equal(montoEnLetras(1218.5), 'mil doscientos dieciocho 50/100 bolivianos');
  assert.equal(montoEnLetras(0.07), 'cero 07/100 bolivianos');
});

test('sacosDe suma sacos y big bags, no granel', () => {
  assert.equal(sacosDe({ saco_50: 600, saco_40: 20, big_bag_1200: 4, granel: 26 }), 624);
  assert.equal(sacosDe({}), 0);
});

test('P4: texto y signo de los ajustes con tipo', () => {
  assert.equal(textoAjuste({ monto: -50, motivo: 'llegaron tarde', tipo: 'multa' }), 'Multa: llegaron tarde');
  assert.equal(textoAjuste({ monto: 30, motivo: 'descarga de urea', tipo: 'extra' }), 'Extra: descarga de urea');
  assert.equal(textoAjuste({ monto: -20, motivo: 'viejo', tipo: null }), 'Descuento: viejo');
  assert.equal(textoAjuste({ monto: 10, motivo: 'otro', tipo: 'otro' }), 'Extra: otro');
  assert.equal(montoConTipo(50, 'sacos_rotos'), -50);
  assert.equal(montoConTipo(-15, 'extra'), 15);
  assert.equal(montoConTipo(-5, 'otro'), -5);
});

test('P4: tope de anticipos del 80 % y anticipos vigentes', () => {
  assert.equal(topeAnticipo(420), 336);
  assert.equal(topeAnticipo(0), 0);
  assert.equal(topeAnticipo(-10), 0);
  const a = (id: string, anulado: string | null) => ({ id, anulado_en: anulado }) as AnticipoEstiba;
  assert.deepEqual(anticiposVigentes([a('1', null), a('2', '2026-12-01T10:00:00Z')]).map((x) => x.id), ['1']);
  assert.deepEqual(anticiposVigentes(null), []);
});

import { movimientos, totalesMovimientos, saldoCuadrilla, cargaDelMes, rangoSemana, mesValido, type FilaPago, type FilaAnticipo, type FilaLiquidacion } from '../src/lib/estibaHistorial.ts';

const pago = (x: Partial<FilaPago>): FilaPago => ({
  id: 'p', semana: '2026-11-23', cuadrilla_id: 'q1', total_bs: 852, pagada_en: '2026-12-01T14:00:00Z', numero: 'EST-2026-0001',
  fecha_pago: '2026-12-01', medio: 'efectivo', referencia: null, recibio: 'Robin', recibio_ci: '6482315', comprobante: 'r.jpg', nota: null,
  anulado_en: null, motivo_anulacion: null, cuadrilla: { nombre: 'Los Valientes', jefe: 'Robin' }, ...x,
});
const ant = (x: Partial<FilaAnticipo>): FilaAnticipo => ({
  id: 'a', numero: 'ANT-2026-0001', semana: '2026-11-30', cuadrilla_id: 'q1', fecha: '2026-12-02', monto_bs: 300, medio: 'qr', referencia: 'QR1',
  recibio: 'Robin', recibio_ci: '6482315', comprobante: 'a.jpg', nota: null, supera_tope: false, creado_en: '2026-12-02T15:00:00Z',
  anulado_en: null, motivo_anulacion: null, cuadrilla: { nombre: 'Los Valientes', jefe: 'Robin' }, ...x,
});

test('P5: movimientos ordenados y totales sin anulados', () => {
  const lista = movimientos(
    [pago({}), pago({ id: 'p2', numero: 'EST-2026-0002', total_bs: 100, anulado_en: '2026-12-02T10:00:00Z' }),
      pago({ id: 'p3', numero: null, fecha_pago: null, pagada_en: '2026-11-25T02:00:00Z', comprobante: null, medio: null, total_bs: 500, cuadrilla_id: 'q2', cuadrilla: { nombre: 'Otra', jefe: 'Pedro' } })],
    [ant({})],
  );
  assert.deepEqual(lista.map((m) => m.id), ['a', 'p2', 'p', 'p3']);
  assert.equal(lista.at(-1)!.fecha, '2026-11-24', 'el pago antiguo usa el día de Bolivia en que se marcó');
  const t = totalesMovimientos(lista);
  assert.equal(t.total, 1652);
  assert.equal(t.pagado, 1352);
  assert.equal(t.semanas, 2);
  assert.equal(t.anticipos, 300);
  assert.equal(t.anulados, 1);
  assert.equal(t.sinComprobante, 1);
  assert.deepEqual(t.porMedio, { efectivo: 852, qr: 300, sin_medio: 500 });
  assert.deepEqual(t.porCuadrilla.map((c) => [c.nombre, c.total, c.semanas]), [['Los Valientes', 1152, 1], ['Otra', 500, 1]]);
});

test('P5: saldo de la cuadrilla y carga del mes', () => {
  const l = (x: Partial<FilaLiquidacion>): FilaLiquidacion => ({ id: 'l', semana: '2026-11-02', cuadrilla_id: 'q1', estado: 'pagada', camiones: 2, unidades: { saco_50: 1180 }, total_bs: 826, ...x });
  const liqs = [l({}), l({ id: 'l2', semana: '2026-11-23', estado: 'aprobada', camiones: 3, unidades: { saco_50: 1740 }, total_bs: 852 }),
    l({ id: 'l3', semana: '2026-11-16', estado: 'pagada', total_bs: 0, saldo_bs: -80 }), l({ id: 'l4', semana: '2026-11-09', saldo_bs: -20, saldo_llevado_a: 'l3' })];
  const s = saldoCuadrilla(liqs);
  assert.equal(s.porPagar, 852);
  assert.equal(s.semanasPorPagar[0]!.semana, '2026-11-23');
  assert.equal(s.enContra, -80);
  assert.deepEqual(cargaDelMes(liqs, '2026-11'), { sacos: 1180 + 1740 + 1180 + 1180, camiones: 9, semanas: 4 });
  assert.deepEqual(cargaDelMes(liqs, '2026-12'), { sacos: 0, camiones: 0, semanas: 0 });
});

test('P5: rango de la semana y mes válido', () => {
  assert.equal(rangoSemana('2026-11-23'), '23 al 29 nov');
  assert.equal(rangoSemana('2026-11-30'), '30 nov al 6 dic');
  assert.equal(mesValido('2026-11', '2026-12-03'), '2026-11');
  assert.equal(mesValido('2027-01', '2026-12-03'), '2026-12');
  assert.equal(mesValido('nada', '2026-12-03'), '2026-12');
});

// ── v5 (revisión del 12-dic): pasos de la semana, anticipos por aprobar o por firmar, pendientes ──
import { estadoAnticipo, pasaAAprobacion, pasosSemana, textoSemanaPendiente } from '../src/lib/estiba.ts';

test('pasos de la semana: Cargando → Cerrar → Aprobar → Pagar, con el que falta marcado', () => {
  const actual = (estado: Parameters<typeof pasosSemana>[0], terminada: boolean) => pasosSemana(estado, terminada).find((p) => p.estado === 'actual')?.id ?? null;
  assert.equal(actual('abierta', false), 'cargando');
  assert.equal(pasosSemana('abierta', false)[0]!.titulo, 'Cargando');
  assert.equal(actual('abierta', true), 'cerrar');
  assert.equal(pasosSemana('abierta', true)[0]!.titulo, 'Cargó');
  assert.equal(actual('cerrada', true), 'aprobar');
  assert.equal(actual('aprobada', true), 'pagar');
  assert.equal(actual('pagada', true), null);
  assert.ok(pasosSemana('pagada', true).every((p) => p.estado === 'hecho'));
  assert.equal(pasosSemana('abierta', true)[1]!.quien, 'gerencia o administrador');
});

test('estado del anticipo: anulado, por aprobar, por firmar o firmado', () => {
  assert.equal(estadoAnticipo({ anulado_en: '2026-12-01T10:00:00Z', por_aprobar: true, comprobante: false }), 'anulado');
  assert.equal(estadoAnticipo({ anulado_en: null, por_aprobar: true, comprobante: false }), 'por_aprobar');
  assert.equal(estadoAnticipo({ anulado_en: null, por_aprobar: false, comprobante: false }), 'por_firmar');
  assert.equal(estadoAnticipo({ anulado_en: null, por_aprobar: false, comprobante: true }), 'firmado');
  // Liquidaciones anteriores a la v5 no traen el campo: se toman como firmadas.
  assert.equal(estadoAnticipo({ anulado_en: null }), 'firmado');
});

test('anticipo grande pasa a aprobación: más de Bs 1.000 o más de la mitad de lo acumulado', () => {
  const d = { anticipos: 100, por_aprobar: 0, aprobar_desde: 1000, mitad: 125 };
  assert.equal(pasaAAprobacion(20, d), false);
  assert.equal(pasaAAprobacion(30, d), true);
  assert.equal(pasaAAprobacion(1001, { ...d, mitad: 5000 }), true);
  assert.equal(pasaAAprobacion(1000, { ...d, anticipos: 0, mitad: 5000 }), false);
});

test('pendiente de una semana anterior en una línea', () => {
  assert.equal(textoSemanaPendiente({
    semana: '2026-11-30',
    sin_cuadrilla: [{ asignacion_id: 'a', placa: '5995RXD', mision: 'M1', fin_carga: '' }, { asignacion_id: 'b', placa: null, mision: 'M2', fin_carga: '' }],
    por_cerrar: [{ cuadrilla_id: 'q', nombre: 'Los Valientes', monto: 2037 }], por_aprobar: [], por_pagar: [],
  }), '2 camiones sin cuadrilla (5995RXD, M2) · Los Valientes por cerrar (Bs 2.037,00)');
  assert.equal(textoSemanaPendiente({ semana: '2026-11-30', sin_cuadrilla: [], por_cerrar: [], por_aprobar: [], por_pagar: [{ cuadrilla_id: 'q', nombre: 'A', monto: null }] }), 'A por pagar');
});

test('v5: un anticipo por aprobar no sale de caja; el recibo usa el nombre del día', () => {
  const lista = movimientos(
    [pago({ cuadrilla_nombre: 'Externa vieja', cuadrilla_jefe: 'Robin' })],
    [ant({}), ant({ id: 'a2', numero: 'ANT-2026-0002', monto_bs: 1500, comprobante: null, por_aprobar: true, aprobado_en: null }),
      ant({ id: 'a3', numero: 'ANT-2026-0003', monto_bs: 1200, comprobante: null, por_aprobar: true, aprobado_en: '2026-12-03T10:00:00Z' })],
  );
  assert.equal(lista.find((m) => m.id === 'p')!.cuadrilla, 'Externa vieja');
  assert.equal(lista.find((m) => m.id === 'a2')!.por_aprobar, true);
  assert.equal(lista.find((m) => m.id === 'a3')!.por_aprobar, false);
  const t = totalesMovimientos(lista);
  assert.equal(t.anticipos, 1500, 'cuentan el firmado (300) y el aprobado (1.200), no el por aprobar');
  assert.equal(t.porAprobar, 1);
  assert.equal(t.sinComprobante, 1, 'el aprobado sin foto queda por firmar; el por aprobar no cuenta');
});
