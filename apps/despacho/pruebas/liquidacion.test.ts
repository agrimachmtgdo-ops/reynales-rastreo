// Pruebas de la liquidación sugerida de transportistas (R3b). Se corren con: pnpm --filter @reynales/despacho test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  detalleEvento, liquidacion, mesesAtras, nombreMes, normalizarEventos, rangoMes, reglasSinMonto,
  type DatosEventos, type EventoTransportista, type ReglaLiquidacion,
} from '../src/lib/liquidacion.ts';

const ev = (t: string, tipo: EventoTransportista['tipo'], estado: EventoTransportista['estado'], monto: number | null): EventoTransportista => ({
  clave: `${tipo}:${t}-${Math.random()}`, tipo, fecha: '2026-12-05T12:00:00Z', datos: null, asignacion_id: 'a', tramo: 1, placa: 'P',
  mision_id: 'm', mision_codigo: 'MSN', transportista_id: t, transportista: t.toUpperCase(), modo: monto === null ? 'sin_monto' : 'fijo',
  monto, estado, motivo: null, nota: null, revisado_por: null, revisado_en: null,
});
const regla = (tipo: ReglaLiquidacion['tipo'], modo: ReglaLiquidacion['modo'], monto: number | null, umbral: number | null = null): ReglaLiquidacion =>
  ({ tipo, modo, monto, umbral, vigente_desde: '2026-01-01', vigente: true });

test('penalidad suma solo los eventos que cuentan; justificado no cuenta; por revisar sí', () => {
  const d: DatosEventos = {
    eventos: [ev('a', 'ausencia', 'confirmado', 400), ev('a', 'tarde_fabrica', 'por_revisar', 200), ev('a', 'desvio', 'justificado', 300)],
    viajes: [{ transportista_id: 'a', transportista: 'A', viajes: 6 }], reglas: [regla('incentivo', 'fijo', 500, 4)], tolerancia_pct: 0.5, tipo_cambio: 6.96,
  };
  const [f] = liquidacion(d);
  assert.equal(f.cuentan, 2);
  assert.equal(f.porRevisar, 1);
  assert.equal(f.penalidad, 600);
  assert.equal(f.incentivo, 0);
  assert.equal(f.neto, -600);
});

test('incentivo: mes sin eventos que cuenten y al menos el mínimo de viajes', () => {
  const d: DatosEventos = {
    eventos: [ev('b', 'desvio', 'justificado', 300)],
    viajes: [{ transportista_id: 'b', transportista: 'B', viajes: 4 }, { transportista_id: 'c', transportista: 'C', viajes: 3 }],
    reglas: [regla('incentivo', 'fijo', 500, 4)], tolerancia_pct: 0.5, tipo_cambio: 6.96,
  };
  const filas = liquidacion(d);
  const b = filas.find((x) => x.transportista_id === 'b')!;
  const c = filas.find((x) => x.transportista_id === 'c')!;
  assert.equal(b.incentivo, 500);
  assert.equal(b.neto, 500);
  assert.equal(c.incentivo, 0, '3 viajes no alcanzan el mínimo de 4');
});

test('sin monto: el evento cuenta pero no suma; el incentivo sin monto se marca', () => {
  const d: DatosEventos = {
    eventos: [ev('a', 'precinto', 'por_revisar', null)],
    viajes: [{ transportista_id: 'a', transportista: 'A', viajes: 5 }, { transportista_id: 'b', transportista: 'B', viajes: 5 }],
    reglas: [regla('incentivo', 'sin_monto', null, 4)], tolerancia_pct: 0.5, tipo_cambio: 6.96,
  };
  const filas = liquidacion(d);
  const a = filas.find((x) => x.transportista_id === 'a')!;
  const b = filas.find((x) => x.transportista_id === 'b')!;
  assert.equal(a.sinMonto, 1);
  assert.equal(a.penalidad, 0);
  assert.equal(b.incentivo, 0);
  assert.equal(b.incentivoSinMonto, true);
});

test('reglas sin monto para el aviso: el faltante por valor no cuenta como sin monto', () => {
  const reglas = [regla('ausencia', 'fijo', 400), regla('faltante', 'valor', null), regla('desvio', 'sin_monto', null),
    { ...regla('precinto', 'fijo', 100), vigente: false }];
  assert.deepEqual(reglasSinMonto(reglas), ['tarde_fabrica', 'retraso_transito', 'desvio', 'precinto', 'incentivo']);
});

test('normaliza montos que llegan como texto', () => {
  const d = normalizarEventos({ eventos: [{ ...ev('a', 'faltante', 'confirmado', null), monto: '812.00' }], viajes: [{ transportista_id: 'a', transportista: 'A', viajes: '3' }], reglas: [], tolerancia_pct: '0.5', tipo_cambio: '6.96' });
  assert.equal(d.eventos[0].monto, 812);
  assert.equal(d.viajes[0].viajes, 3);
  assert.equal(d.tolerancia_pct, 0.5);
});

test('detalle y meses', () => {
  assert.equal(detalleEvento({ tipo: 'tarde_fabrica', datos: { minutos: 180 } }), 'Llegó 3 h 0 min después de la hora de presentación');
  assert.match(detalleEvento({ tipo: 'retraso_transito', datos: { horas: 9, horas_bloqueo: 4 } }), /descontadas 4 h de bloqueo/);
  assert.deepEqual(rangoMes('2026-02'), { desde: '2026-02-01', hasta: '2026-02-28' });
  assert.equal(nombreMes('2026-12'), 'Diciembre 2026');
  assert.deepEqual(mesesAtras('2026-01', 3), ['2026-01', '2025-12', '2025-11']);
});
