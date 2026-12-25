import test from 'node:test';
import assert from 'node:assert/strict';
import { estadoOrigen, estadoSilo, leerCambio, subtotales, textoAviso, type FilaAbastecimiento, type HistorialSilo, type OrigenSoya, type TramoSoya } from '../src/lib/origenSoya.ts';

const tramo = (silo: string | null, kg: number, falta = 0): TramoSoya => ({ orden: 1, fila: 'f', silo, producto: 'Soya', desde: '2027-01-12T08:00:00-04:00', hasta: '2027-01-12T12:00:00-04:00', parte_pct: 50, kg, asignado_kg: kg - falta, falta_kg: falta, lotes: [] });
const caso = (tramos: TramoSoya[], x: Partial<OrigenSoya> = {}): OrigenSoya => ({
  aplica: true, activo: true, abierto: false, historial: [{ id: '1', anulado_en: null } as HistorialSilo], silo_actual: 'S-1',
  reparto: { total_kg: tramos.reduce((s, t) => s + t.kg, 0), asignado_kg: tramos.reduce((s, t) => s + t.asignado_kg, 0), falta_kg: tramos.reduce((s, t) => s + t.falta_kg, 0), sin_silo_kg: tramos.filter((t) => !t.silo).reduce((s, t) => s + t.kg, 0), tramos, dudas: [] }, ...x,
});
const llano = (s: string) => s.replace(/\s/g, ' ');

test('sin silo confirmado se pide; nunca se supone el de siempre', () => {
  assert.equal(estadoOrigen(caso([], { historial: [], abierto: true })).texto, 'Confirme qué silo está alimentando la línea.');
  assert.equal(estadoOrigen(caso([], { historial: [{ id: '1', anulado_en: '2027-01-12' } as HistorialSilo] })).tono, 'rojo');
  assert.match(llano(estadoOrigen(caso([tramo(null, 800), tramo('S-1', 4000)])).texto), /^800 kg de soya no tienen silo/);
});
test('lo que un silo no tenía es una diferencia de inventario, no soya de otro silo', () => {
  const e = estadoOrigen(caso([tramo('S-1', 5000, 1200)]));
  assert.equal(e.tono, 'oro');
  assert.match(llano(e.texto), /S-1 no tenía 1\.200 kg .* no se descuenta de otro silo/);
  assert.equal(estadoOrigen(caso([tramo('S-1', 5000), tramo('S-4', 3000)])).texto, 'La soya salió de S-1 y S-4.');
});
test('el aviso propone y deja claro que hay que confirmar', () => {
  const a = textoAviso({ silo: 'S-1', queda_kg: 5000, horas: 2.9, necesita_kg: 18000, propuesta: [{ silo: 'S-1', kg: 5000 }, { silo: 'S-4', kg: 13000 }], sin_cubrir_kg: 0 }, true);
  assert.equal(a.titulo, 'S-1 alcanza para 2,9 horas más.');
  assert.match(llano(a.detalle), /S-1, 5\.000 kg; S-4, 13\.000 kg.*lo confirma/);
});
test('solo se elige un silo que sirve; uno agotado en libros sí, porque la diferencia tiene que verse', () => {
  assert.equal(estadoSilo({ estado: 'agotado' }).elegible, true);
  for (const estado of ['requiere_autorizacion', 'incompatible', 'retenido', 'mezclado', 'no_habilitado', 'posterior', 'vacio'] as const) assert.equal(estadoSilo({ estado }).elegible, false);
});
test('lo pendiente se suma aparte y el total cuadra', () => {
  const f = (clase: FilaAbastecimiento['clase'], kg: number) => ({ clase, kg }) as FilaAbastecimiento;
  const s = subtotales([f('materia_prima', 3605.2), f('aditivo', 1100)], caso([tramo('S-1', 5000, 1394.8)]), 4900);
  assert.deepEqual([s.soya, s.his, s.ingredientes, s.pendiente, s.descontada, s.requerida], [3605.2, 0, 1100, 6294.8, 4705.2, 11000]);
});
test('el cambio pide hora y motivo; confirmar al empezar, solo el silo', () => {
  const d = { silo: 'a', hora: '', motivo: '', nota: '' };
  assert.deepEqual(leerCambio(d, false), { ok: true });
  assert.equal((leerCambio({ ...d, silo: '' }, false) as { campo?: string }).campo, 'silo');
  assert.equal((leerCambio(d, true) as { campo?: string }).campo, 'hora');
  assert.equal((leerCambio({ ...d, hora: '25:10' }, true) as { campo?: string }).campo, 'hora');
  assert.equal((leerCambio({ ...d, hora: '10:15' }, true) as { campo?: string }).campo, 'motivo');
  assert.equal((leerCambio({ ...d, hora: '10:15', motivo: 'otro' }, true) as { campo?: string }).campo, 'nota');
  assert.deepEqual(leerCambio({ ...d, hora: '10:15', motivo: 'agotado' }, true), { ok: true });
});
