// Pruebas del puntaje de transportistas (R7b). Se corren con: pnpm --filter @reynales/despacho test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  accionSugerida, costosPorRuta, costosPorTransportista, estadoDe, evaluarServicio, metasServicio, puntajeDe, riesgosDe,
  type DatosServicio, type EntregaServicio, type ViajeServicio,
} from '../src/lib/evaluacion.ts';

const viaje = (id: string, t: string, tramo: 1 | 2, extra: Partial<ViajeServicio> = {}): ViajeServicio => ({
  id, tramo, transportista_id: t, transportista: t.toUpperCase(), salida: '2026-11-10T12:00:00Z', mision_id: 'm', mision: 'MSN', placa: 'P',
  inspeccionado: false, rechazado: false, ...extra,
});
const entrega = (id: string, t: string, tramo: 1 | 2, extra: Partial<EntregaServicio> = {}): EntregaServicio => ({
  id, tramo, transportista_id: t, transportista: t.toUpperCase(), entrega: '2026-11-12T12:00:00Z', mision_id: 'm', mision: 'MSN', placa: 'P',
  minutos_viaje: 600, minutos_sin_senal: 0, prueba: 'sin_novedad', ...extra,
});
const metas = metasServicio(80);

test('puntaje: todo en meta da 100 y un indicador bueno no tapa a uno malo', () => {
  assert.equal(puntajeDe([{ valor: 1, meta: 0.95, peso: 50 }, { valor: 0.9, meta: 0.9, peso: 50 }]), 100);
  // Presentación 80 % (meta 95 %) con todo lo demás perfecto: 30 × 0,842 + 70 = 95,26.
  const p = puntajeDe([
    { valor: 0.8, meta: 0.95, peso: 30 }, { valor: 1, meta: 0.9, peso: 25 }, { valor: 1, meta: 0.95, peso: 15 },
    { valor: 1, meta: 0.8, peso: 15 }, { valor: 1, meta: 0.98, peso: 15 },
  ])!;
  assert.ok(Math.abs(p - 95.263) < 0.01, String(p));
  assert.equal(puntajeDe([{ valor: null, meta: 1, peso: 30 }]), null);
});

test('estados: cumple desde 95, atención hasta 10 puntos debajo', () => {
  assert.equal(estadoDe(95), 'cumple');
  assert.equal(estadoDe(94.9), 'atencion');
  assert.equal(estadoDe(85), 'atencion');
  assert.equal(estadoDe(84.9), 'no_cumple');
  assert.equal(estadoDe(null), 'pocos_datos');
});

test('pocos datos: 2 viajes no tienen puntaje ni puesto', () => {
  const d: DatosServicio = {
    cumplimiento: [{ transportista_id: 'a', transportista: 'A', asignados: 2, llegaron: 2, con_hora: 2, puntuales: 2, ausencias: 0 }],
    viajes: [viaje('1', 'a', 1, { inspeccionado: true }), viaje('2', 'a', 1, { inspeccionado: true })],
    entregas: [],
  };
  const [f] = evaluarServicio(d, metas);
  assert.equal(f!.viajes, 2);
  assert.equal(f!.puntaje, null);
  assert.equal(f!.estado, 'pocos_datos');
  assert.equal(f!.puesto, null);
});

test('indicador faltante: su peso se reparte y con 3 indicadores ya hay puntaje', () => {
  const d: DatosServicio = {
    cumplimiento: [{ transportista_id: 'a', transportista: 'A', asignados: 4, llegaron: 3, con_hora: 3, puntuales: 3, ausencias: 1 }],
    viajes: ['1', '2', '3'].map((id) => viaje(id, 'a', 1, { inspeccionado: true })),
    entregas: [],
  };
  const [f] = evaluarServicio(d, metas);
  assert.equal(f!.medidos, 3);
  const pesos = Object.fromEntries(f!.indicadores.map((i) => [i.id, Math.round(i.peso * 100) / 100]));
  assert.deepEqual(pesos, { presentacion: 42.86, puntualidad: 35.71, calidad: 21.43, senal: 0, entrega: 0 });
  // Presentación 75 % → 0,7895 × 42,86 + 35,71 + 21,43 = 90,98 → Atención.
  assert.ok(Math.abs(f!.puntaje! - 90.98) < 0.01, String(f!.puntaje));
  assert.equal(f!.estado, 'atencion');
  assert.equal(f!.puesto, 1);
});

test('rankings por tramo: el del tramo 2 no entra al ranking del tramo 1', () => {
  const d: DatosServicio = {
    cumplimiento: [{ transportista_id: 'a', transportista: 'A', asignados: 3, llegaron: 3, con_hora: 3, puntuales: 3, ausencias: 0 }],
    viajes: [
      ...['1', '2', '3'].map((id) => viaje(id, 'a', 1, { inspeccionado: true })),
      ...['4', '5', '6'].map((id) => viaje(id, 'b', 2)),
    ],
    entregas: [
      entrega('4', 'b', 2), entrega('5', 'b', 2), entrega('6', 'b', 2, { prueba: 'con_novedad', minutos_sin_senal: 300 }),
    ],
  };
  const filas = evaluarServicio(d, metas);
  const t1 = filas.filter((f) => f.tramo === 1);
  const t2 = filas.filter((f) => f.tramo === 2);
  assert.deepEqual(t1.map((f) => f.transportista_id), ['a']);
  assert.deepEqual(t2.map((f) => f.transportista_id), ['b']);
  const b = t2[0]!;
  // Señal: 1.500 de 1.800 min = 83 % (meta 80 %) → 1; entrega 2 de 3 = 66,7 % (meta 98 %) → 0,68. 50 + 34,01 = 84,01.
  assert.ok(Math.abs(b.puntaje! - 84.01) < 0.01, String(b.puntaje));
  assert.equal(b.estado, 'no_cumple');
  assert.equal(b.puesto, 1);
  assert.equal(b.entregasConNovedad, 1);
});

test('costos: diferencia contra el promedio de la misma ruta', () => {
  const v = (t: string, costo: number | null, tn: number, ruta = 'X') => ({
    transportista_id: t, transportista: t, tramo: 1, origen: 'Fábrica', destino: ruta, toneladas: tn, costo_bs: costo, costo_usd: costo === null ? null : costo / 6.96,
  });
  const viajes = [v('a', 3000, 30), v('a', 3000, 30), v('b', 4500, 30), v('b', null, 30), v('c', 9000, 30, 'Puno')];
  const rutas = costosPorRuta(viajes);
  const x = rutas.find((r) => r.ruta === 'Fábrica → X')!;
  assert.equal(x.porTnBs, 10500 / 90);
  const c = costosPorTransportista(viajes);
  const a = c.find((t) => t.transportista_id === 'a')!;
  const b = c.find((t) => t.transportista_id === 'b')!;
  assert.ok(Math.abs(a.difRuta! - (6000 / (60 * (10500 / 90)) - 1)) < 1e-9);
  assert.ok(b.difRuta! > 0.1);
  assert.equal(b.pctSinCosto, 0.5);
  // Puno tiene un solo transportista: no hay con quién comparar.
  assert.equal(c.find((t) => t.transportista_id === 'c')!.difRuta, null);
});

test('riesgos y acción sugerida', () => {
  const r = riesgosDe({ viajes: 5, totalViajes: 10, ausencias: 2, pctSinCosto: 0.2, puntajesMeses: [98, 92, 88] });
  assert.deepEqual(r.map((x) => x.id), ['dependencia', 'ausencias', 'sin_costo', 'caida']);
  assert.deepEqual(riesgosDe({ viajes: 2, totalViajes: 4, ausencias: 0 }), []);
  assert.equal(accionSugerida('cumple', 0.05), 'Mantener o darle más viajes');
  assert.equal(accionSugerida('cumple', 0.15), 'Negociar el precio');
  assert.equal(accionSugerida('cumple', null), 'Mantener o darle más viajes');
  assert.equal(accionSugerida('atencion', -0.3), 'Conversar con datos en la reunión mensual');
  assert.equal(accionSugerida('no_cumple', null), 'Reducir viajes o aplicar la penalidad acordada');
  assert.equal(accionSugerida('pocos_datos', null), 'Seguir midiendo');
});
