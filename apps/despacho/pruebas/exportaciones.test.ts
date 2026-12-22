import { test } from 'node:test';
import assert from 'node:assert/strict';
import { advertencias, filtrarExportaciones, type CamionExportacion } from '../src/lib/exportaciones.ts';

const base: CamionExportacion = {
  asignacion_id: 'a', placa: '1234ABC', mision_id: 'm', mision: 'MSN-1', cliente: 'Molino Ejemplo', etapa: 'programado', fecha: '2026-12-22', envio: 1, pedido_id: 'p', pedido: 'PED-1',
  cotizacion_id: 'c', proforma: '1/26', alcance: 'controlado', contrato: 'vigente', anticipo: 'confirmado', fuera_programa: null, autorizado_por: null, autorizado_en: null, autorizado_motivo: null,
};
const textos = (c: Partial<CamionExportacion>) => advertencias({ ...base, ...c }).map((x) => `${x.texto}|${x.tono}`);

test('un camión sin pedido siempre advierte, aunque no haya datos de contrato', () => {
  assert.deepEqual(textos({ alcance: 'sin_envio', contrato: 'sin_dato', anticipo: 'sin_dato' }), ['Misión sin envío ni pedido|error']);
  assert.deepEqual(textos({ alcance: 'sin_pedido', contrato: 'sin_dato', anticipo: 'sin_dato' }), ['Envío sin pedido|error']);
});
test('comprobante presentado no es anticipo confirmado', () => {
  assert.deepEqual(textos({}), []);
  assert.deepEqual(textos({ anticipo: 'presentado' }), ['Anticipo por confirmar|espera']);
  assert.deepEqual(textos({ anticipo: 'confirmado_parcial' }), ['Anticipo por confirmar|espera']);
  assert.deepEqual(textos({ contrato: 'falta', anticipo: 'falta' }), ['Falta contrato y anticipo|error']);
});
test('pedido anterior al control: advierte sin marcarlo como detenido', () => {
  assert.deepEqual(textos({ alcance: 'anterior', contrato: 'falta', anticipo: 'sin_condiciones' }), ['Falta contrato|espera', 'Pedido sin condición de pago|espera']);
});
test('filtros', () => {
  const filas = [base, { ...base, asignacion_id: 'b', placa: '9', alcance: 'sin_envio' as const, pedido: null }, { ...base, asignacion_id: 'c', anticipo: 'presentado' as const, autorizado_en: '2026-12-22' }];
  const ids = (f: { q?: string; estado?: string }) => filtrarExportaciones(filas, f).map((x) => x.asignacion_id).join('');
  assert.deepEqual([ids({}), ids({ estado: 'resolver' }), ids({ estado: 'sin_pedido' }), ids({ estado: 'anticipo' }), ids({ estado: 'autorizados' }), ids({ q: '1234 no' }), ids({ q: 'ped-1' })], ['abc', 'bc', 'b', 'c', 'c', '', 'ac']);
});
