import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  calcularLiquidacion, calcularLinea, equivalente, errorSolapePrecio, montoTexto, numeroLiquidacion, precioTexto, precioVigente,
  redondeoLinea, textoEstadoLiquidacion, textoRegla, type MicroloteLiquidar,
} from '../src/lib/acopioLiquidacion.ts';
import { casos, HOY, precios, reglas } from './casosLiquidacionAcopio.ts';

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
