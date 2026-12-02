import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  METAS_ADOPCION_INICIALES as M, casos, deLaSemana, domingoDe, estadoDe, gpsUtil, indicadores, leerMetasAdopcion, lunesDe,
  porTransportista, semanasHasta, type CamionAdopcion, type DatosAdopcion,
} from '../src/lib/adopcion.ts';

const camion = (x: Partial<CamionAdopcion>): CamionAdopcion => ({
  id: 'a', mision_id: 'm', mision: 'MSN-1', tramo: 1, ultimo: 1, transportista_id: 't1', transportista: 'Trans A', placa: '1234ABC',
  chofer: 'Juan', telefono: null, etapa: 'entregado', salida: '2026-12-01T14:00:00Z', fin: '2026-12-02T02:00:00Z',
  minutos_viaje: 600, minutos_sin_senal: 0, con_ticket: true, con_prueba: true, prueba_con_foto: true, ...x,
});

test('semana de lunes a domingo, en hora de Bolivia', () => {
  assert.equal(lunesDe('2026-12-02'), '2026-11-30'); // miércoles
  assert.equal(lunesDe('2026-11-30'), '2026-11-30'); // lunes
  assert.equal(lunesDe('2026-12-06'), '2026-11-30'); // domingo
  assert.equal(domingoDe('2026-11-30'), '2026-12-06');
  assert.deepEqual(semanasHasta('2026-11-30', 3), ['2026-11-16', '2026-11-23', '2026-11-30']);
  // Salida el lunes 7 a las 02:00 UTC = domingo 6 a las 22:00 en Bolivia: semana anterior.
  const d: DatosAdopcion = { camiones: [camion({ salida: '2026-12-07T02:00:00Z' })], envios: [], misiones: [] };
  assert.equal(deLaSemana(d, '2026-11-30').camiones.length, 1);
  assert.equal(deLaSemana(d, '2026-12-07').camiones.length, 0);
});

test('GPS útil: al menos 80 % del viaje con señal', () => {
  assert.equal(gpsUtil(camion({ minutos_sin_senal: 120 }), M), true); // 80 %
  assert.equal(gpsUtil(camion({ minutos_sin_senal: 121 }), M), false);
  assert.equal(gpsUtil(camion({ minutos_viaje: 0 }), M), null); // sin medir
});

test('semáforo: verde en meta, ámbar a menos de 10 puntos, rojo más abajo, pocos datos con menos de 5', () => {
  assert.equal(estadoDe(9, 10, 90), 'cumple');
  assert.equal(estadoDe(8, 10, 90), 'atencion');
  assert.equal(estadoDe(7, 10, 90), 'no_cumple');
  assert.equal(estadoDe(0, 4, 90), 'pocos_datos');
});

test('cada indicador cuenta lo suyo', () => {
  const d: DatosAdopcion = {
    camiones: [
      camion({ id: 'a1' }),
      camion({ id: 'a2', con_ticket: false, minutos_sin_senal: 600, prueba_con_foto: false }),
      camion({ id: 'a3', etapa: 'en_ruta', fin: null, con_prueba: false, prueba_con_foto: false }), // aún no entrega: no cuenta para prueba
      camion({ id: 'a4', tramo: 1, ultimo: 2, con_prueba: false, prueba_con_foto: false }), // tramo 1 con transbordo: la prueba es del tramo 2
      camion({ id: 'a5', tramo: 2, ultimo: 2, con_ticket: false }), // tramo 2: no lleva ticket
    ],
    envios: [
      { id: 'e1', pedido: 'PED-1', cliente: 'Cliente', numero: 1, fecha_carga: '2026-12-01', toneladas: 29, mision_id: 'm', mision: 'MSN-1' },
      { id: 'e2', pedido: 'PED-1', cliente: 'Cliente', numero: 2, fecha_carga: '2026-12-01', toneladas: 29, mision_id: null, mision: null },
    ],
    misiones: [
      { id: 'm', codigo: 'MSN-1', salida: '2026-12-01T14:00:00Z', exige: true, completo: true, faltaban: [] },
      { id: 'n', codigo: 'MSN-2', salida: '2026-12-01T14:00:00Z', exige: true, completo: false, faltaban: ['Factura'] },
      { id: 'o', codigo: 'MSN-3', salida: '2026-12-01T14:00:00Z', exige: false, completo: true, faltaban: [] },
    ],
  };
  const r = Object.fromEntries(indicadores(d, M).map((x) => [x.id, x]));
  assert.deepEqual([r.viajes!.cumplen, r.viajes!.total], [1, 2]);
  assert.deepEqual([r.gps!.cumplen, r.gps!.total], [4, 5]);
  assert.deepEqual([r.ticket!.cumplen, r.ticket!.total], [3, 4]);
  assert.deepEqual([r.prueba!.cumplen, r.prueba!.total], [2, 3]);
  assert.deepEqual([r.documentos!.cumplen, r.documentos!.total], [1, 2]);
  assert.equal(r.viajes!.estado, 'pocos_datos');

  const lista = casos(d, M);
  assert.deepEqual(lista.map((c) => c.indicador), ['viajes', 'gps', 'ticket', 'prueba', 'documentos']);
  assert.match(lista[0]!.motivo, /envío 2 .* sin misión/);
  assert.equal(lista[3]!.motivo, 'Prueba de entrega sin foto de la guía');
  assert.equal(lista[3]!.chofer, 'Juan');
  assert.match(lista[4]!.motivo, /Factura/);

  const [t] = porTransportista(d.camiones, M);
  assert.equal(t!.viajes, 5);
  assert.deepEqual(t!.prueba, { cumplen: 2, total: 3 });
});

test('metas: valores guardados o, si faltan, los iniciales', () => {
  assert.deepEqual(leerMetasAdopcion(null), M);
  assert.equal(leerMetasAdopcion({ gps_pct: '85' }).gps_pct, 85);
});
