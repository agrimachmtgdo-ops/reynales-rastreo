import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoAlcance, situacionCaso, textoDiferencia } from '../src/lib/noConforme.ts';
import { nombreEstadoLote, resumenInventario } from '../src/lib/lotesProducidos.ts';

test('la diferencia del reproceso queda por investigar, nunca como merma', () => {
  assert.equal(textoDiferencia({ diferencia_kg: -40 }), 'Diferencia de −40 kg, por investigar');
  assert.equal(textoDiferencia({ diferencia_kg: 0 }), 'Sin diferencia de peso');
  assert.equal(textoDiferencia({ diferencia_kg: null }), null);
});
test('el alcance separa lo que está en el patio de lo que ya salió', () => {
  const a = { lotes: [], ventas: [], responsables: [], salidas: [
    { lote: 'A', mision: 'M1', etapa: 'programado', en_planta: true, kg: 1000, fecha: null }, { lote: 'A', mision: 'M2', etapa: 'en_ruta', en_planta: false, kg: 500, fecha: null }] };
  assert.deepEqual(avisoAlcance(a), ['1.000 kg están cargados en un camión que no salió: avise a Almacén y Portería.', '500 kg ya salieron en camión.']);
});
test('estados: nombre visible y suma aparte de lo disponible', () => {
  assert.equal(nombreEstadoLote('en_reproceso'), 'En reproceso');
  assert.equal(situacionCaso({ tipo: 'reproceso', resultado: null, cerrado_en: null }).texto, 'En reproceso');
  const r = resumenInventario([{ estado: 'rechazado', saldo_kg: 100, vence: null }, { estado: 'en_reproceso', saldo_kg: 50, vence: null }, { estado: 'liberado', saldo_kg: 10, vence: null }], '2026-12-24');
  assert.equal(r.liberadoKg, 10); assert.equal(r.retenidoKg, 150); assert.equal(r.enProcesoKg, 0);
});
