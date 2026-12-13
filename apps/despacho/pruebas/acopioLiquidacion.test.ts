import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  calcularLiquidacion, calcularLinea, equivalente, errorSolapePrecio, montoTexto, numeroLiquidacion, precioTexto, precioVigente,
  redondeoLinea, redondeoLineaPct, textoDescuentoLinea, textoEstadoLiquidacion, textoRegla, type DescuentoPactado, type MicroloteLiquidar,
  type ReglasLiquidacion,
} from '../src/lib/acopioLiquidacion.ts';
import { casos, HOY, ml, precios, reglas } from './casosLiquidacionAcopio.ts';

for (const c of casos) {
  test(`caso del Excel · ${c.nombre}`, () => {
    const r = calcularLiquidacion(c.boletas, { ...reglas, ...c.reglas }, precios, c.moneda, c.tipoCambio);
    assert.deepEqual(r.bloqueos, c.bloqueos ?? []);
    assert.deepEqual(
      r.lineas.map((l) => ({ codigo: l.codigo, reclasificacion: l.reclasificacion, liquidada: l.clase_liquidada, bruto: l.importe_bruto, importe: l.importe })),
      c.lineas,
    );
    assert.equal(r.total, c.total, 'el total es la suma de las líneas redondeadas');
    assert.equal(r.total_kg, c.totalKg);
    assert.equal(r.total_otra_moneda, c.otraMoneda);
  });
}

test('el total suma líneas ya redondeadas (no redondea la suma de importes sin redondear)', () => {
  // Tres microlotes de 0,01 kg a 0,5 USD/kg: cada línea 0,005 → 0,01; el total es 0,03 (sin redondear por línea sería 0,02).
  const m = (n: number): MicroloteLiquidar => ({
    id: `m${n}`, codigo: `ML-1-${n}`, kg: 0.01, estado: 'liberado', clase_id: 'c4', clase: 'C4', boleta_id: 'b', boleta_numero: 1, fecha: HOY,
    calidad: { origen: 'boleta', valores: { dano_mayor: 0, dano_menor: 0, impurezas_criticas: 0, granos_onza: 70 }, calibres: [] },
  });
  const r = calcularLiquidacion([{ id: 'b', numero: 1, neto_kg: 0.03, microlotes: [m(1), m(2), m(3)] }], reglas,
    [{ id: 'p', clase_id: 'c4', moneda: 'USD', precio_kg: 0.5, vigente_desde: HOY, vigente_hasta: null }], 'USD', 6.96);
  assert.deepEqual(r.lineas.map((l) => l.importe), [0.01, 0.01, 0.01]);
  assert.equal(r.total, 0.03);
});

test('redondeo de una línea en enteros, igual que acopio_redondeo_linea de la base', () => {
  // 55 USD − 30 Bs con 6,96: 50,6896… → 50,69 (en millonésimas).
  assert.equal(redondeoLinea(55_000_000n, -30_000_000n, 'USD', 6.96), 50.69);
  // 79,52 USD a Bs − 29,82 Bs: 523,6392 → 523,64.
  assert.equal(redondeoLinea(-29_820_000n, 79_520_000n, 'BOB', 6.96), 523.64);
  // Justo en ,005: hacia arriba.
  assert.equal(redondeoLinea(54_505_000n, 0n, 'USD', 6.96), 54.51);
  // Los descuentos superan el precio: 0.
  assert.equal(redondeoLinea(-1_000_000n, 0n, 'USD', 6.96), 0);
  assert.equal(equivalente(1077.28, 'USD', 6.96), 7497.87);
  assert.equal(equivalente(941.24, 'BOB', 6.96), 135.24);
  assert.equal(equivalente(0, 'BOB', 6.96), 0);
});

test('descuentos que superan el precio dejan la línea en 0, con nota', () => {
  const m: MicroloteLiquidar = {
    id: 'x', codigo: 'ML-X', kg: 10, estado: 'liberado', clase_id: 'c4', clase: 'C4', boleta_id: 'b', boleta_numero: 1, fecha: HOY,
    calidad: { origen: 'microlote', valores: { dano_mayor: 20, dano_menor: 20, impurezas_criticas: 0, granos_onza: 70 }, calibres: [] },
  };
  const r = calcularLinea(m, reglas, [{ id: 'p', clase_id: 'c4', moneda: 'USD', precio_kg: 0.12, vigente_desde: HOY, vigente_hasta: null }], 'USD', 6.96);
  assert.ok('linea' in r);
  assert.equal(r.linea.importe_bruto, 1.2);
  assert.equal(r.linea.importe, 0);
  assert.deepEqual(r.linea.notas, ['Los descuentos superan el precio: la línea queda en 0.']);
});

test('sin rubro de conteo ni límites (reglas neutras) no se reclasifica', () => {
  const caso = casos[0];
  const r = calcularLiquidacion(caso.boletas, { ...reglas, conteoRubro: null }, precios, 'USD', 6.96);
  assert.deepEqual(r.lineas.map((l) => `${l.codigo}:${l.reclasificacion}:${l.clase_liquidada}`), [
    'ML-003001-1:sin_regla:C1', 'ML-003001-2:sin_regla:C2', 'ML-003002-1:sin_regla:C3', 'ML-003002-2:exento:PARTIDO', 'ML-003002-3:sin_regla:C4',
  ]);
  const sinRegla = calcularLiquidacion(caso.boletas, { ...reglas, metodo: 'ninguno' }, precios, 'USD', 6.96);
  assert.equal(sinRegla.lineas[1].clase_liquidada, 'C2');
});

test('un microlote que ya está en otra liquidación no se liquida otra vez', () => {
  const b = casos[2].boletas[0];
  const r = calcularLiquidacion([{ ...b, microlotes: [{ ...b.microlotes[0], liquidacion: { numero: 7, estado: 'en_revision' } }, b.microlotes[1]] }],
    { ...reglas, metodo: 'distribucion' }, precios, 'USD', 6.96);
  assert.deepEqual(r.bloqueos, ['ML-003004-1 ya está en la liquidación 7 (en revision).']);
  assert.equal(r.total, 84.99);
});

test('precio vigente por fecha y solapes (como guardar_precio_acopio)', () => {
  assert.equal(precioVigente(precios, 'c1', HOY)?.precio_kg, 1.2);
  assert.equal(precioVigente(precios, 'c1', '2027-01-16')?.precio_kg, 1.3);
  assert.equal(precioVigente(precios, 'c1', '2026-12-15'), null);
  // Un precio nuevo del C2 desde mañana cierra el abierto: no hay solape.
  assert.equal(errorSolapePrecio(precios, 'c2', '2027-01-16', null), null);
  // Del C1 desde hace cinco días se superpone con el de hasta hoy.
  assert.match(errorSolapePrecio(precios, 'c1', '2027-01-10', null) ?? '', /^Ya hay un precio de ese calibre vigente del 16\/12\/2026 al 15\/01\/2027/);
  // Uno cerrado antes de empezar el abierto: sin solape.
  assert.equal(errorSolapePrecio(precios, 'c3', '2026-01-01', '2026-06-30'), null);
});

test('textos', () => {
  assert.equal(montoTexto(1077.28, 'USD'), '1.077,28 USD');
  assert.equal(montoTexto(941.24, 'BOB'), '941,24 Bs');
  assert.equal(precioTexto(1.2, 'USD'), '1,20 USD/kg');
  assert.equal(precioTexto(0.0525, 'BOB'), '0,0525 Bs/kg');
  assert.equal(numeroLiquidacion(12), 'L-00012');
  assert.equal(textoEstadoLiquidacion('en_revision'), 'En revisión');
  const r = calcularLiquidacion(casos[0].boletas, reglas, precios, 'USD', 6.96);
  assert.equal(textoRegla(r.lineas[1]), 'Conteo 61 > 52,5: baja de C2 a C3');
  assert.equal(textoRegla(r.lineas[0]), 'Conteo 44 ≤ 44,1: conforme');
  assert.equal(textoRegla(r.lineas[2]), 'Conteo 90: pasa todos los calibres, se paga C4');
});

test('precio pactado de la boleta: se paga en la línea conforme; la reclasificada va con la tabla (como la base)', () => {
  const b = casos[0].boletas[1]!;
  const pactado = { precio_kg: 1.5, moneda: 'USD' as const, motivo: 'Precio acordado con María' };
  const r = calcularLiquidacion([{ ...b, microlotes: b.microlotes.map((m) => ({ ...m, pactado })) }], reglas, precios, 'USD', 6.96);
  const [m1, m2] = r.lineas;
  // ML-003001-1 C1 conforme: 500 × 1,50 = 750,00; daño mayor 9 > 8 → −0,10 × 500 → 700,00.
  assert.equal(m1!.importe_bruto, 750);
  assert.equal(m1!.importe, 700);
  assert.deepEqual(m1!.tramos, [{ clase_id: 'c1', codigo: 'C1', kg: 500, precio_id: null, pactado: true, moneda: 'USD', precio_kg: 1.5, motivo: 'Precio acordado con María' }]);
  assert.deepEqual(m1!.notas, ['Precio pactado de la boleta: 1,5 USD/kg.']);
  // ML-003001-2 baja de C2 a C3: tabla de precios, 397,60 como sin pactado.
  assert.equal(m2!.reclasificacion, 'reclasificado');
  assert.equal(m2!.importe, 397.6);
  assert.equal(m2!.tramos[0]!.precio_id, 'p-c3');
  assert.deepEqual(m2!.notas, ['La boleta tiene precio pactado, pero este microlote se reclasificó: se paga con la tabla de precios.']);
  assert.equal(r.total, 1097.6);
});

test('reparto: la parte de un calibre no exento sin límite cargado se paga como el declarado, nunca hacia arriba', () => {
  // Caso 3 con el C4 sin límite: su parte (8,00 kg) va con el C2 declarado. C2 188,01 × 1,05 = 197,4105 + C3 12 × 0,85
  // = 10,20 → 207,6105 → 207,61 (como la prueba 435 de la base).
  const sinLimite = { ...reglas, metodo: 'distribucion' as const, calibres: reglas.calibres.map((c) => (c.clase_id === 'c4' ? { ...c, limite_conteo: null } : c)) };
  const r = calcularLinea(casos[2].boletas[0]!.microlotes[0]!, sinLimite, precios, 'USD', 6.96);
  assert.ok('linea' in r);
  assert.equal(r.linea.tramos.map((t) => `${t.codigo}:${t.kg.toFixed(2)}`).join(','), 'C2:188.01,C3:12.00');
  assert.equal(r.linea.importe, 207.61);
});

test('reparto por el mayor resto: ninguna parte queda negativa y suman los kg del microlote', () => {
  // 0,02 kg C1 con 25 % de cada calibre: los pisos son 0 y las dos centésimas van a las dos primeras partes (mismo resto,
  // en el orden de la muestra). Con «el último lleva lo que queda» el C4 quedaba en −0,01.
  const m = ml('ML-1-1', 1, 0.02, 'c1', 'liberado', { granos: 40, calibres: [['c1', 25], ['c2', 25], ['c3', 25], ['c4', 25]] });
  const r = calcularLinea(m, { ...reglas, metodo: 'distribucion' }, precios, 'USD', 6.96);
  assert.ok('linea' in r);
  assert.equal(r.linea.reclasificacion, 'reparto');
  assert.equal(r.linea.tramos.map((t) => `${t.codigo}:${t.kg}`).join(','), 'C1:0.01,C2:0.01');
});

test('calibre declarado inactivo: su límite vale (como la base); si el conteo lo pasa y no queda a qué bajarlo, aviso claro', () => {
  // C4 dado de baja (con su fila de límite) y sin ningún calibre activo peor: un conteo dentro de su límite es conforme.
  const inactivo = { ...reglas, calibres: reglas.calibres.map((c) => (c.clase_id === 'c4' ? { ...c, activo: false } : c)) };
  const conforme = calcularLinea(ml('ML-1-1', 1, 10, 'c4', 'liberado', { granos: 84 }), inactivo, precios, 'USD', 6.96);
  assert.ok('linea' in conforme);
  assert.equal(conforme.linea.reclasificacion, 'conforme');
  assert.equal(conforme.linea.clase_liquidada, 'C4');
  // Conteo 90 > 84: ningún calibre activo de límite igual o mayor que 80 → no se liquida, con el mismo texto que la base.
  const pasa = calcularLinea(ml('ML-1-2', 1, 10, 'c4', 'liberado', { granos: 90 }), inactivo, precios, 'USD', 6.96);
  assert.deepEqual(pasa, { bloqueo: 'ML-1-2: el conteo 90 pasa el límite del calibre C4 y no hay un calibre activo igual o peor con límite para pagarlo: revise los límites de calibre en Precios y reglas.' });
  // Un C2 que pasa todo baja al peor activo (C3), no al C4 inactivo.
  const c2 = calcularLinea(ml('ML-1-3', 1, 10, 'c2', 'liberado', { granos: 70 }), inactivo, precios, 'USD', 6.96);
  assert.ok('linea' in c2);
  assert.equal(c2.linea.reclasificacion, 'fuera_escala');
  assert.equal(c2.linea.clase_liquidada, 'C3');
});

// ---------------------------------------------------------------------------
// Descuentos por porcentaje de los kg, por cada punto sobre el umbral (20271209000100)
// ---------------------------------------------------------------------------

test('redondeo con porcentaje en enteros, igual que acopio_redondeo_linea_pct de la base (434)', () => {
  const M = (n: number) => BigInt(Math.round(n * 1_000_000));
  const P = (n: number) => BigInt(Math.round(n * 1_000_000));
  assert.equal(redondeoLineaPct(M(1200), 0n, 0n, 0n, P(3), 'USD', 6.96), 1164);
  assert.equal(redondeoLineaPct(M(55), M(-30), 0n, 0n, 0n, 'USD', 6.96), redondeoLinea(M(55), M(-30), 'USD', 6.96));
  assert.equal(redondeoLineaPct(M(10.005), 0n, 0n, 0n, 1n, 'USD', 6.96), 10); // 10,004999… → 10,00 (un redondeo intermedio daría 10,01)
  assert.equal(redondeoLineaPct(M(100), 0n, 0n, 0n, P(100), 'USD', 6.96), 0);
  assert.equal(redondeoLineaPct(M(100), 0n, M(50), 0n, P(60), 'USD', 6.96), 0); // nunca menos de 0
  assert.equal(redondeoLineaPct(0n, M(10000), 0n, M(30), P(2.5), 'USD', 6.96), 1396.55);
});

/** Reglas de prueba con daño mayor 1 % desde 1 % y daño menor 0,5 % desde 5 % (porcentaje de los kg), impurezas por monto. */
const reglasPct: ReglasLiquidacion = {
  ...reglas,
  descuentos: [
    { regla: 'dano_mayor', nombre: 'Daño mayor', rubro: 'dano_mayor', umbral: 1, monto_kg: null, moneda: 'USD', activo: true, orden: 1, forma: 'pct_kg_por_punto', pct_por_punto: 1 },
    { regla: 'dano_menor', nombre: 'Daño menor', rubro: 'dano_menor', umbral: 5, monto_kg: null, moneda: 'USD', activo: true, orden: 2, forma: 'pct_kg_por_punto', pct_por_punto: 0.5 },
    { regla: 'impurezas_criticas', nombre: 'Impurezas críticas', rubro: 'impurezas_criticas', umbral: 1, monto_kg: 0.05, moneda: 'USD', activo: true, orden: 3, forma: 'monto_kg' },
  ],
};
const PRECIO_C4 = [{ id: 'p', clase_id: 'c4', moneda: 'USD' as const, precio_kg: 0.55, vigente_desde: HOY, vigente_hasta: null }];
const mlPct = (valores: Record<string, number>, pactados?: DescuentoPactado[]): MicroloteLiquidar => ({
  id: 'x', codigo: 'ML-P', kg: 100, estado: 'liberado', clase_id: 'c4', clase: 'C4', boleta_id: 'b', boleta_numero: 1, fecha: HOY,
  calidad: { origen: 'microlote', valores: { dano_mayor: 0, dano_menor: 0, impurezas_criticas: 0, granos_onza: 70, ...valores }, calibres: [] },
  descuentosPactados: pactados,
});

test('daño mayor 1 % desde 1 % con análisis 4 %: (4 − 1) × 1 = 3 % de los kg; un monto por kg se resta aparte', () => {
  const r = calcularLinea(mlPct({ dano_mayor: 4, impurezas_criticas: 2 }), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r);
  // 100 kg × 0,55 = 55; × (1 − 3 %) = 53,35; − 100 kg × 0,05 = 48,35.
  assert.equal(r.linea.importe_bruto, 55);
  assert.equal(r.linea.importe, 48.35);
  assert.deepEqual([r.linea.pct_descontado, r.linea.kg_descontados, r.linea.kg_pagados], [3, 3, 97]);
  const dm = r.linea.descuentos.find((d) => d.regla === 'dano_mayor')!;
  assert.deepEqual([dm.aplica, dm.forma, dm.pct_aplicado, dm.kg_descontados, dm.origen], [true, 'pct_kg_por_punto', 3, 3, 'general']);
  assert.equal(textoDescuentoLinea(dm), 'Daño mayor 4 (1 % por punto desde 1): −3 % = 3 kg');
  // Justo en el umbral no aplica.
  const r2 = calcularLinea(mlPct({ dano_mayor: 1 }), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r2);
  assert.deepEqual([r2.linea.importe, r2.linea.pct_descontado, r2.linea.kg_pagados], [55, 0, 100]);
});

test('los porcentajes se suman con tope en 100 %: la línea queda en 0, con nota', () => {
  const r = calcularLinea(mlPct({ dano_mayor: 61, dano_menor: 95 }), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r);
  // 60 % + 45 % = 105 % → 100 %.
  assert.deepEqual([r.linea.importe, r.linea.pct_descontado, r.linea.kg_descontados, r.linea.kg_pagados], [0, 100, 100, 0]);
  assert.ok(r.linea.notas.includes('Los descuentos por porcentaje suman 105 %: se descuenta el 100 %.'));
});

test('descuento pactado con el productor: sus valores en lugar de los generales, o exento, según la fecha de la boleta', () => {
  const pactado: DescuentoPactado = { id: 'pp1', regla: 'dano_mayor', activo: true, forma: 'pct_kg_por_punto', umbral: 2, pct_por_punto: 0.5,
    monto_kg: null, moneda: null, vigente_desde: HOY, vigente_hasta: null };
  const r = calcularLinea(mlPct({ dano_mayor: 4 }, [pactado]), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r);
  // (4 − 2) × 0,5 = 1 %: 55 × 0,99 = 54,45.
  assert.equal(r.linea.importe, 54.45);
  const dm = r.linea.descuentos.find((d) => d.regla === 'dano_mayor')!;
  assert.deepEqual([dm.origen, dm.pactado_id, dm.pct_aplicado], ['pactado', 'pp1', 1]);
  const exento: DescuentoPactado = { ...pactado, id: 'pp2', activo: false, forma: null, umbral: null, pct_por_punto: null };
  const r2 = calcularLinea(mlPct({ dano_mayor: 4 }, [exento]), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r2);
  assert.equal(r2.linea.importe, 55);
  assert.ok(r2.linea.notas.includes('Exento del descuento por daño mayor (pactado con el productor).'));
  assert.equal(textoDescuentoLinea(r2.linea.descuentos.find((d) => d.regla === 'dano_mayor')!), 'Daño mayor: exento (pactado)');
  // Un pactado que todavía no vale en la fecha de la boleta no cuenta: se usa el general (3 %).
  const futuro: DescuentoPactado = { ...pactado, id: 'pp3', vigente_desde: '2999-01-01' };
  const r3 = calcularLinea(mlPct({ dano_mayor: 4 }, [futuro]), reglasPct, PRECIO_C4, 'USD', 6.96);
  assert.ok('linea' in r3);
  assert.equal(r3.linea.importe, 53.35);
});
