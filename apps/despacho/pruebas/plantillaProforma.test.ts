// E8 · Revisión de la plantilla de la proforma antes de enviarla (función whatsapp-enviar).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoPlantilla, botonesConPayload, revisarPlantillaProforma } from '../../../supabase/functions/whatsapp-enviar/plantillaProforma.ts';

const pdf = { type: 'HEADER', format: 'DOCUMENT' };
const cuerpo = { type: 'BODY', text: 'Estimado(a) {{1}}: proforma {{2}}' };

test('plantilla completa: PDF y los dos botones, con su índice', () => {
  const r = revisarPlantillaProforma([pdf, cuerpo, { type: 'BUTTONS', buttons: [
    { type: 'QUICK_REPLY', text: 'Tengo una consulta' }, { type: 'QUICK_REPLY', text: 'Acepto la proforma' }] }]);
  assert.deepEqual(r, { ok: true, indiceAcepto: 1, indiceConsulta: 0 });
  if (!r.ok) return;
  const b = botonesConPayload(r);
  assert.deepEqual(b.map((x) => [x.index, (x.parameters as { payload: string }[])[0].payload]), [['1', 'acepto'], ['0', 'consulta']]);
});

test('sin PDF como encabezado: avisa y no envía', () => {
  const r = revisarPlantillaProforma([{ type: 'HEADER', format: 'TEXT' }, cuerpo, { type: 'BUTTONS', buttons: [
    { type: 'QUICK_REPLY', text: 'Acepto la proforma' }, { type: 'QUICK_REPLY', text: 'Tengo una consulta' }] }]);
  assert.equal(r.ok, false);
  if (r.ok) return;
  assert.deepEqual(r.faltas, ['el PDF como encabezado (documento)']);
  assert.match(avisoPlantilla('proforma_reynales', r.faltas), /^No se envió: a la plantilla «proforma_reynales» le falta el PDF/);
});

test('sin botones, o con un botón que no es de respuesta rápida', () => {
  const sin = revisarPlantillaProforma([pdf, cuerpo]);
  assert.equal(sin.ok, false);
  if (!sin.ok) assert.equal(sin.faltas.length, 2);
  const url = revisarPlantillaProforma([pdf, cuerpo, { type: 'BUTTONS', buttons: [
    { type: 'URL', text: 'Acepto la proforma' }, { type: 'QUICK_REPLY', text: 'Tengo una consulta' }] }]);
  assert.equal(url.ok, false);
  if (!url.ok) assert.deepEqual(url.faltas, ['el botón de respuesta rápida «Acepto la proforma»']);
});

test('reconoce los botones sin importar mayúsculas ni tildes', () => {
  const r = revisarPlantillaProforma([pdf, { type: 'buttons', buttons: [
    { type: 'quick_reply', text: 'ACEPTO' }, { type: 'quick_reply', text: 'Tengo una CONSULTA' }] }]);
  assert.equal(r.ok, true);
});

test('sin componentes: faltan las tres cosas', () => {
  const r = revisarPlantillaProforma(undefined);
  assert.equal(r.ok, false);
  if (!r.ok) assert.equal(r.faltas.length, 3);
});
