// Pruebas del puntaje de transportistas v2 (R3a). Se corren con: pnpm --filter @reynales/despacho test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  accionSugerida, colorDe, costosPorRuta, costosPorTransportista, estadoDe, evaluarServicio, indicadorQueMasResta, metasServicio,
  puntajeDe, puntosDe, responsableSugerido, riesgosDe, transitoDe, ventanaHasta, viajesQueRestan,
  type DatosServicio, type ViajeServicio,
} from '../src/lib/evaluacion.ts';

const viaje = (id: string, t: string, tramo: 1 | 2, extra: Partial<ViajeServicio> = {}): ViajeServicio => ({
  id, tramo, transportista_id: t, transportista: t.toUpperCase(), salida: '2026-11-10T12:00:00Z', mision_id: 'm', mision: 'MSN', placa: 'P',
  inspeccionado: false, rechazado: false, ...extra,
});
const metas = metasServicio(80);
const muchos = (n: number, t: string, tramo: 1 | 2, extra: (k: number) => Partial<ViajeServicio> = () => ({})) =>
  Array.from({ length: n }, (_, k) => viaje(`${t}${tramo}-${k}`, t, tramo, extra(k)));

test('escala lineal: 0 en el piso, 100 en la meta, 50 a mitad de camino', () => {
  const u = { piso: 0.6, meta: 0.9 };
  assert.equal(puntosDe(0.5, u), 0);
  assert.equal(puntosDe(0.6, u), 0);
  assert.ok(Math.abs(puntosDe(0.75, u) - 0.5) < 1e-9);
  assert.equal(puntosDe(0.9, u), 1);
  assert.equal(puntosDe(1, u), 1);
  assert.equal(colorDe(0.95, u), 'verde');
  assert.equal(colorDe(0.8, u), 'dorado');
  assert.equal(colorDe(0.6, u), 'rojo');
});

test('puntaje ponderado: un indicador en el piso pesa de verdad (no se tapa con los demás)', () => {
  // Tránsito en el piso (0 de 25) y el resto en la meta: 75.
  assert.equal(puntajeDe([
    { valor: 0.6, meta: 0.9, piso: 0.6, peso: 25 }, { valor: 1, meta: 0.95, piso: 0.7, peso: 75 },
  ]), 75);
  assert.equal(puntajeDe([{ valor: null, meta: 1, piso: 0, peso: 30 }]), null);
});

test('estados: 90/80 y desde 8 viajes; de 3 a 7, valor sin estado', () => {
  assert.equal(estadoDe(90, 8), 'cumple');
  assert.equal(estadoDe(89.9, 8), 'atencion');
  assert.equal(estadoDe(80, 8), 'atencion');
  assert.equal(estadoDe(79.9, 8), 'no_cumple');
  assert.equal(estadoDe(95, 7), 'pocos_datos');
  assert.equal(estadoDe(null, 20), 'pocos_datos');
});

test('tránsito: a tiempo hasta 2 h después de lo estimado, más las horas de bloqueo', () => {
  const eta = '2026-11-12T12:00:00Z';
  assert.deepEqual(transitoDe({ eta_hasta: eta, llegada: '2026-11-12T13:59:00Z' })?.aTiempo, true);
  assert.equal(transitoDe({ eta_hasta: eta, llegada: '2026-11-12T14:01:00Z' })?.aTiempo, false);
  assert.equal(transitoDe({ eta_hasta: eta, llegada: '2026-11-12T20:00:00Z', horas_bloqueo: 7 })?.aTiempo, true);
  assert.equal(transitoDe({ eta_hasta: null, llegada: '2026-11-12T20:00:00Z' }), null);
  assert.equal(transitoDe({ eta_hasta: eta, llegada: '2026-11-12T21:00:00Z' })?.horasTarde, 9);
});

test('responsable sugerido igual que en la base', () => {
  assert.equal(responsableSugerido('sin_novedad', 29000, 29000, 'roto', 0.5), 'transportista');
  assert.equal(responsableSugerido('dano', 29000, 29000, null, 0.5), 'transportista');
  assert.equal(responsableSugerido('humedad', 29000, 29000, null, 0.5), 'fabrica');
  assert.equal(responsableSugerido('sin_novedad', 29000, 28500, null, 0.5), 'transportista');
  assert.equal(responsableSugerido('sin_novedad', 29000, 28950, null, 0.5), null);
  assert.equal(responsableSugerido('faltante', 29000, 28950, null, 0.5), 'por_determinar');
  assert.equal(responsableSugerido('otra', null, null, null, 0.5), 'por_determinar');
});

test('pocos datos: 2 viajes sin puntaje; 5 viajes con valor pero sin estado ni puesto', () => {
  const d: DatosServicio = {
    cumplimiento: [
      { transportista_id: 'a', transportista: 'A', asignados: 2, llegaron: 2, con_hora: 2, puntuales: 2, ausencias: 0 },
      { transportista_id: 'b', transportista: 'B', asignados: 5, llegaron: 5, con_hora: 5, puntuales: 5, ausencias: 0 },
    ],
    viajes: [...muchos(2, 'a', 1, () => ({ inspeccionado: true })), ...muchos(5, 'b', 1, () => ({ inspeccionado: true }))],
  };
  const filas = evaluarServicio(d, metas);
  const a = filas.find((f) => f.transportista_id === 'a')!;
  const b = filas.find((f) => f.transportista_id === 'b')!;
  assert.equal(a.puntaje, null);
  assert.equal(a.estado, 'pocos_datos');
  assert.equal(b.puntaje, 100);
  assert.equal(b.estado, 'pocos_datos');
  assert.equal(b.puesto, null);
});

test('tramo 1: pesos 25/15/25/15/10/10 y el que más resta', () => {
  // 10 viajes: 6 llegan a tiempo y 4 tarde (60 % = piso → 0 de 25); el resto perfecto. Faltante: 10 de 10 sin novedad.
  const d: DatosServicio = {
    cumplimiento: [{ transportista_id: 'a', transportista: 'A', asignados: 10, llegaron: 10, con_hora: 10, puntuales: 10, ausencias: 0 }],
    viajes: muchos(10, 'a', 1, (k) => ({
      inspeccionado: true, eta_hasta: '2026-11-12T12:00:00Z', llegada: k < 6 ? '2026-11-12T12:00:00Z' : '2026-11-12T20:00:00Z',
      control: 'ok', minutos_viaje: 600, minutos_sin_senal: 0,
    })),
  };
  const [f] = evaluarServicio(d, metas);
  const pesos = Object.fromEntries(f!.indicadores.map((i) => [i.id, Math.round(i.peso)]));
  assert.deepEqual(pesos, { presentacion: 25, puntualidad: 15, transito: 25, faltante: 15, calidad: 10, incidencias: 0, senal: 10 });
  assert.equal(f!.puntaje, 75);
  assert.equal(f!.estado, 'no_cumple');
  assert.equal(f!.puesto, 1);
  assert.equal(indicadorQueMasResta(f!), 'transito');
  const r = viajesQueRestan(d, 'a', 1, metas);
  assert.equal(r.filter((x) => x.indicador === 'transito').length, 4);
  assert.match(r[0]!.texto, /8 h después/);
});

test('tramo 2: faltante solo a cargo del transportista; fábrica no resta; incidencias cuentan', () => {
  const d: DatosServicio = {
    cumplimiento: [],
    viajes: muchos(10, 'b', 2, (k) => ({
      control: k === 0 ? 'transportista' : k === 1 ? 'fabrica' : 'ok',
      incidencias: k === 2 ? ['desvio_ruta'] : [],
      minutos_viaje: 600, minutos_sin_senal: 0,
    })),
  };
  const [f] = evaluarServicio(d, metas);
  const faltante = f!.indicadores.find((i) => i.id === 'faltante')!;
  assert.equal(faltante.num, 9);
  assert.equal(faltante.den, 10);
  // Sin tránsito medido: pesos 30/15/15 → 50/25/25. Faltante 90 % (piso 85, meta 98) = 0,3846; incidencias 90 % = 0,75.
  assert.ok(Math.abs(f!.puntaje! - (50 * (0.05 / 0.13) + 25 * 0.75 + 25)) < 1e-6, String(f!.puntaje));
  assert.equal(f!.conNovedad, 1);
});

test('costos: ruta del tramo y comparación contra los DEMÁS (sin contarse a sí mismo)', () => {
  const v = (t: string, costo: number | null, tn: number, tramo = 1, destino = 'El Alto', km: number | null = 900) => ({
    transportista_id: t, transportista: t, tramo, origen: 'Fábrica', destino: 'Desaguadero', tramo_origen: tramo === 1 ? 'Fábrica' : 'El Alto',
    tramo_destino: tramo === 1 ? destino : 'Desaguadero', distancia_km: km, toneladas: tn, costo_bs: costo, costo_usd: costo === null ? null : costo / 6.96,
  });
  const viajes = [v('a', 3000, 30), v('a', 3000, 30), v('b', 4500, 30), v('b', null, 30), v('c', 2000, 30, 2), v('d', 9000, 30, 1, 'Puno')];
  const rutas = costosPorRuta(viajes);
  assert.deepEqual(rutas.map((r) => r.ruta).sort(), ['El Alto → Desaguadero', 'Fábrica → El Alto', 'Fábrica → Puno']);
  const c = costosPorTransportista(viajes, 1);
  const a = c.find((t) => t.transportista_id === 'a')!;
  const b = c.find((t) => t.transportista_id === 'b')!;
  // a: 100 Bs/t contra b 150 Bs/t → −33 %; b contra a → +50 %.
  assert.ok(Math.abs(a.difRuta! - (100 / 150 - 1)) < 1e-9);
  assert.ok(Math.abs(b.difRuta! - 0.5) < 1e-9);
  assert.ok(Math.abs(a.porTnKmBs! - 6000 / (60 * 900)) < 1e-12);
  assert.equal(b.pctSinCosto, 0.5);
  assert.equal(c.find((t) => t.transportista_id === 'd')!.difRuta, null);
  assert.equal(c.find((t) => t.transportista_id === 'c'), undefined);
});

test('riesgos, acción sugerida y ventana de 90 días', () => {
  const r = riesgosDe({ viajes: 5, totalViajes: 10, ausencias: 2, pctSinCosto: 0.2 });
  assert.deepEqual(r.map((x) => x.id), ['dependencia', 'ausencias', 'sin_costo']);
  assert.equal(accionSugerida('cumple', 0.05), 'Mantener o darle más viajes');
  assert.equal(accionSugerida('cumple', 0.15), 'Negociar el precio');
  assert.equal(accionSugerida('atencion', 0.3), 'Conversar con datos en la reunión mensual');
  assert.equal(accionSugerida('no_cumple', null), 'Darle menos viajes');
  assert.equal(accionSugerida('pocos_datos', null), 'Seguir midiendo');
  assert.deepEqual(ventanaHasta('2026-12-09'), { desde: '2026-09-11', hasta: '2026-12-09' });
});
