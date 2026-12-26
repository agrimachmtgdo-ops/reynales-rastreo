import { test } from 'node:test';
import assert from 'node:assert/strict';
import type { ConteoCorte, PartidaConteo } from '../src/lib/confiabilidad.ts';
import { anotadoPor, explicarDiferencia, hojasConteo, type RegistrosConteo } from '../src/lib/registrosConteo.ts';

const partida = (x: Partial<PartidaConteo>): PartidaConteo => ({ id: 'p1', categoria: 'granel', silo_id: 's1', lote_id: null, nombre: 'EJ-01', producto: 'Harina de ejemplo', presentacion: null, ubicacion: null, unidades: null, contado_kg: 14000, metodo: 'visual',
  resultado: 'estimada', confiabilidad: 'baja', detalle: {}, responsable: 'Pareja A', nota: null, registrado_en: '2027-03-10T20:30:00Z', teorico_kg: 15000, diferencia_kg: -1000, libros_detalle: null, recontar: true, reconteo: null, ...x });
const registros = (x: Partial<RegistrosConteo> = {}): RegistrosConteo => ({ tardios: 1, por_confirmar: 0, posteriores: 0, ajustes: 0, abierto_por: 'Ana', abierto_en: '2027-03-10T19:02:00Z', cerrado_por: 'Luz', cerrado_en: '2027-03-10T22:00:00Z',
  ubicaciones: [{ silo_id: 's1', lote_id: null, nombre: 'EJ-01', tardio_kg: -1000, por_confirmar_kg: 0 }],
  filas: [{ nombre: 'EJ-01', tipo: 'consumo', clase: 'tardio', estimada: false, kg: -1000, al_corte_kg: -1000, ocurrido_en: '2027-03-10T18:00:00Z', registrado_en: '2027-03-10T20:00:00Z', registrado_por: 'Ana' }],
  anotaciones: [{ partida_id: 'p1', nombre: 'EJ-01', responsable: 'Pareja A', es_reconteo: false, anotado_por: 'Ana', anotado_en: '2027-03-10T20:30:00Z', contado_kg: 14000, anulada_por: null, anulada_en: null }], ...x });

test('un registro tardío explica la diferencia y no cambia la comparación', () => {
  assert.deepEqual(explicarDiferencia(partida({}), registros(), 2), { tardio_kg: -1000, por_confirmar_kg: 0, sin_explicar_kg: 0, explicada: true });
  assert.deepEqual(explicarDiferencia(partida({ contado_kg: 12000 }), registros(), 2), { tardio_kg: -1000, por_confirmar_kg: 0, sin_explicar_kg: -2000, explicada: false });
});
test('sin hora real no explica nada: queda por confirmar', () => {
  const e = explicarDiferencia(partida({}), registros({ ubicaciones: [{ silo_id: 's1', lote_id: null, nombre: 'EJ-01', tardio_kg: 0, por_confirmar_kg: -1000 }] }), 2)!;
  assert.deepEqual([e.explicada, e.sin_explicar_kg, e.por_confirmar_kg], [false, -1000, -1000]);
});
test('sin registros, con el conteo abierto o en otra ubicación no hay explicación', () => {
  assert.equal(explicarDiferencia(partida({}), null, 2), null);
  assert.equal(explicarDiferencia(partida({}), registros({ ubicaciones: null }), 2), null);
  assert.equal(explicarDiferencia(partida({ silo_id: null, lote_id: null }), registros({ ubicaciones: [{ silo_id: null, lote_id: 'l', nombre: 'L', tardio_kg: 5, por_confirmar_kg: 0 }] }), 2), null, 'un hallazgo no toma los tardíos de un lote');
  assert.equal(anotadoPor(registros(), 'p1'), 'Ana');
});
test('el Excel del conteo trae cada responsable y cada fila tiene todas sus columnas', () => {
  const v = { conteo: { id: 'c', corte: '2027-03-10T19:00:00Z', estado: 'cerrado', nota: null, cerrado_en: '2027-03-10T22:00:00Z', criterio_reconteo_pct: 2 }, ve_libros: true, anteriores: [], partidas: [partida({}), partida({ id: 'p2', silo_id: 's2', nombre: 'EJ-02', contado_kg: 5, teorico_kg: 5, diferencia_kg: 0, recontar: false })],
    big_bags: [], silos: [], lotes: [], sin_contar: [{ nombre: 'EJ-03', teorico_kg: 40 }], aparte: [] } as ConteoCorte;
  const h = hojasConteo(v, registros(), 'Empresa de ejemplo');
  for (const x of h) { assert.equal(x.anchos.length, x.encabezado.length, x.nombre); for (const f of x.filas) assert.equal(f.length, x.encabezado.length, x.nombre); }
  const col = (n: string) => h[0]!.encabezado.indexOf(n);
  assert.deepEqual([h[0]!.filas[0]![col('Diferencia (kg)')], h[0]!.filas[0]![col('Diferencia sin explicar (kg)')], h[0]!.filas[1]![col('Diferencia sin explicar (kg)')], h[0]!.filas[0]![col('Anotó')]], [-1000, 0, 0, 'Ana']);
});
