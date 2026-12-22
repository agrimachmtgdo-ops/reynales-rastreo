import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisosPago, filtrarRegularizacion, porMoneda, resumenRegularizacion, resumenSeguidas, type AnticipoPendiente, type ComprasSeguidas, type DocPago, type Regularizacion } from '../src/lib/controlDocumental.ts';

const fila = (x: Partial<Regularizacion>): Regularizacion => ({
  pago_id: '1', codigo: 'P-1', fecha: '2026-12-22', tercero_id: 't', tercero: 'Tornería Núñez', categoria: 'Repuestos', operacion: 'Compra 7', origen_tipo: 'compra', origen_id: 'c', pendientes: [], cumplidos: [], moneda: 'BOB', monto: 10,
  urgente: false, responsable_id: null, responsable: null, autorizo: null, autorizado_en: null, motivo: null, limite: '2026-12-29T23:59:59Z', atraso: 0, estado: 'pendiente', historial: [], ...x });
const filas = [fila({ monto: 0.1 }), fila({ codigo: 'P-2', monto: 0.2, estado: 'vencido', responsable_id: 'u', responsable: 'Ana' }), fila({ codigo: 'A-3', monto: 7, moneda: 'USD' }), fila({ codigo: 'P-4', monto: 99, estado: 'regularizado' })];

test('el resumen no mezcla monedas, suma en centavos y no cuenta lo regularizado', () => {
  const r = resumenRegularizacion(filas, [{ moneda: 'USD', saldo: 5 } as AnticipoPendiente]);
  assert.deepEqual(r, { abiertas: 3, importe: [['BOB', 0.3], ['USD', 7]], vencidas: 1, importeVencido: [['BOB', 0.2]], anticipos: 1, importeAnticipos: [['USD', 5]] });
  assert.deepEqual(porMoneda([], () => 'BOB', () => 1), []);
});
test('la bandeja abre con lo pendiente y busca sin tildes', () => {
  const v = (f: { q?: string; ver?: string }) => filtrarRegularizacion(filas, f).map((x) => x.codigo);
  assert.deepEqual(v({}), ['P-1', 'P-2', 'A-3']);
  assert.deepEqual(v({ ver: 'vencido' }), ['P-2']);
  assert.deepEqual(v({ ver: 'sin_responsable' }), ['P-1', 'A-3']);
  assert.deepEqual(v({ ver: 'regularizado' }), ['P-4']);
  assert.equal(v({ ver: 'todas', q: 'nunez' }).length, 4);
  assert.deepEqual(v({ q: 'ana' }), ['P-2']);
});
test('antes de aprobar se avisan el anticipo previo, la repetición y el fraccionamiento', () => {
  const d = { otros_anticipos: 200, repetido: 'P-9', menor: 'fraccionada' } as DocPago;
  assert.equal(avisosPago(d, 'BOB', (v, m) => `${m} ${v}`).length, 3);
  assert.match(avisosPago(d, 'BOB', (v, m) => `${m} ${v}`)[0]!, /BOB 200/);
  assert.deepEqual(avisosPago({ otros_anticipos: 0, repetido: null, menor: 'menor' } as DocPago, 'BOB', String), []);
  assert.deepEqual(avisosPago(undefined, 'BOB', String), []);
});

test('compras seguidas: resume quién compró y qué documentos faltan', () => {
  const c = (responsable: string | null, pendientes: string[]) => ({ responsable, registro: 'Ana', pendientes });
  const x = { compras: [c('Luis', ['Factura', 'Compra aprobada']), c(null, ['Factura']), c('Luis', [])] } as unknown as ComprasSeguidas;
  assert.deepEqual(resumenSeguidas(x), { responsables: ['Luis', 'Ana'], pendientes: [['Factura', 2], ['Compra aprobada', 1]] });
});
