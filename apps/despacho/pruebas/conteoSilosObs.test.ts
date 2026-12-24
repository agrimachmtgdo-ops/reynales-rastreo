import { test } from 'node:test';
import assert from 'node:assert/strict';
import { apruebaConteo, leerMedidoEn, grupoSilo, puedeCerrarLote, resumenConteo, semaforoConteo, type ConteoSilo, type SiloConteo } from '../src/lib/conteoSilos.ts';

const silo = (x: Partial<SiloConteo>): SiloConteo => ({ id: 's', codigo: 'EX-01', nombre: null, tipo: 'silo', producto: null, saldo_kg: 0, lotes: [], conteo: null, ...x });
const conteo = (x: Partial<ConteoSilo>): ConteoSilo => ({
  id: 'c', kg_sistema: 1190, kg_contado: 0, diferencia_kg: -1190, diferencia_pct: -100, estado: 'por_aprobar', jefe: null, contado_por: null,
  contado_en: '2026-12-14T12:00:00Z', nota: null, aprobado_por: null, aprobado_en: null, motivo: null, recontar_nota: null, ...x,
});

test('obs. 45: grupos de la tabla del conteo', () => {
  assert.equal(grupoSilo(silo({ codigo: 'EX-01' }), true), 'harina', 'silo de producto de una línea');
  assert.equal(grupoSilo(silo({ codigo: 'SH-2', producto: 'Harina integral de soya' })), 'harina');
  assert.equal(grupoSilo(silo({ codigo: 'SI-1', producto: 'Soya en grano' })), 'soya');
  assert.equal(grupoSilo(silo({ codigo: 'DS-1', producto: 'Descarte de soya' })), 'galpones', 'el descarte va con los galpones aunque diga soya');
  assert.equal(grupoSilo(silo({ codigo: 'G1', tipo: 'almacen', producto: 'Soya en grano' })), 'galpones');
  assert.equal(grupoSilo(silo({ codigo: 'T-1', tipo: 'tolva' })), 'otros');
});

test('obs. 45: semáforo mientras se escribe y resumen', () => {
  assert.equal(semaforoConteo(10000, null), null);
  assert.equal(semaforoConteo(10000, 10040), 'dentro');
  assert.equal(semaforoConteo(10000, 10100), 'fuera');
  assert.equal(semaforoConteo(0, 0), 'dentro');
  assert.equal(semaforoConteo(0, 50), 'fuera');
  assert.deepEqual(resumenConteo([
    { estado: 'sin_contar', semaforo: null }, { estado: 'sin_contar', semaforo: 'dentro' }, { estado: 'ok', semaforo: null },
    { estado: 'por_aprobar', semaforo: null }, { estado: 'recontar', semaforo: 'fuera' }, { estado: 'recontar', semaforo: null },
  ]), { dentro: 2, fuera: 2, sinContar: 2 });
});

test('obs. 47: cerrar lote solo con el silo contado en 0 y sin cerrarlo dos veces', () => {
  const desde = { desde: null, recibido_kg: 1190, recepciones: 0, salida_kg: 0, ajustes_kg: 0, otros_kg: 0, saldo_kg: 1190, lotes_no_granel: 0 };
  assert.equal(puedeCerrarLote(silo({ desde_cierre: desde, conteo: conteo({}) })), true);
  assert.equal(puedeCerrarLote(silo({ desde_cierre: desde, conteo: null })), false, 'sin contar');
  assert.equal(puedeCerrarLote(silo({ desde_cierre: desde, conteo: conteo({ kg_contado: 190 }) })), false, 'contado con harina');
  assert.equal(puedeCerrarLote(silo({ desde_cierre: desde, conteo: conteo({ estado: 'recontar' }) })), false);
  assert.equal(puedeCerrarLote(silo({ conteo: conteo({}) })), false, 'sin datos del cierre');
  const cerrado = { id: 'k', hasta: '2026-12-14T13:00:00Z', diferencia_kg: -1190, diferencia_pct: null, recibido_kg: 1190, motivo: 'x', registrado_por: null };
  assert.equal(puedeCerrarLote(silo({ desde_cierre: desde, conteo: conteo({}), ultimo_cierre: cerrado })), false, 'ya cerrado después del conteo');
});

test('conteo semanal de harina: margen propio de 5 %', () => {
  // El sistema dice 40.000 kg y el jefe estima 38.500 kg: 3,75 % de diferencia.
  assert.equal(semaforoConteo(40000, 38500, 5), 'dentro', 'silo de harina (±5 %)');
  assert.equal(semaforoConteo(40000, 38500, 0.5), 'fuera', 'silo de soya (±0,5 %)');
  assert.equal(semaforoConteo(40000, 37900, 5), 'fuera', '5,25 %: fuera también en harina');
});

test('ajuste de harina: lo aprueba gerencia; los demás silos, producción', () => {
  const produccion = { apruebaTurnos: true, apruebaAjustesLote: false };
  const gerencia = { apruebaTurnos: false, apruebaAjustesLote: true };
  assert.equal(apruebaConteo({ es_harina: true }, produccion), false);
  assert.equal(apruebaConteo({ es_harina: true }, gerencia), true);
  assert.equal(apruebaConteo({ es_harina: false }, produccion), true);
  assert.equal(apruebaConteo({}, produccion), true, 'base sin la migración: como siempre');
});

test('hora de la medición: hora de La Paz; vacía, la de registro', () => {
  assert.equal(leerMedidoEn('2026-12-24T15:00'), '2026-12-24T15:00:00-04:00');
  assert.equal(leerMedidoEn(''), null);
  assert.equal(leerMedidoEn('24/12 15:00'), 'mal');
});
