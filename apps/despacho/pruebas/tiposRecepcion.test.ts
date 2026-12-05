import { test } from 'node:test';
import assert from 'node:assert/strict';
import { armarTabla, descuentoRecepcion, pctTabla, textoRango, TABLA_VACIA } from '../src/lib/recepciones.ts';

const tabla = armarTabla([
  { factor: 'humedad', desde: 14.1, descuento_pct: 2 },
  { factor: 'humedad', desde: 13.1, descuento_pct: 1.2 },
  { factor: 'humedad', desde: 15.1, descuento_pct: 3.5 },
  { factor: 'impurezas', desde: 1.1, descuento_pct: 0.8 },
  { factor: 'impurezas', desde: 2.1, descuento_pct: 2 },
], 16, 4);

test('la tabla se ordena por «desde» y guarda los topes', () => {
  assert.deepEqual(tabla.humedad.map((r) => r.desde), [13.1, 14.1, 15.1]);
  assert.equal(tabla.humedadTope, 16);
  assert.equal(tabla.impurezasTope, 4);
});

test('rango que aplica: el «desde» más alto que no pase el valor', () => {
  assert.equal(pctTabla(tabla.humedad, 12.9), 0);
  assert.equal(pctTabla(tabla.humedad, 13.1), 1.2);
  assert.equal(pctTabla(tabla.humedad, 14.2), 2);
  assert.equal(pctTabla(tabla.humedad, 18), 3.5);
  assert.equal(pctTabla([], 14), null);
});

test('descuento igual que la base: 24.240 kg con 14,2 % y 1,8 % = 678,7 kg', () => {
  const d = descuentoRecepcion(24240, 14.2, 1.8, true, tabla);
  assert.equal(d.kg, 678.7);
  assert.equal(d.pctHumedad, 2);
  assert.equal(d.pctImpurezas, 0.8);
});

test('sin tabla: soya con la fórmula de siempre; aditivo sin descuento', () => {
  assert.equal(descuentoRecepcion(20000, 14, 2, true, TABLA_VACIA).kg, 429.9);
  assert.equal(descuentoRecepcion(20000, 14, 2, false, TABLA_VACIA).kg, 0);
});

test('texto del rango para la pantalla', () => {
  assert.equal(textoRango(tabla.humedad, 14.2), 'Rango 14,1–15,0 % → descuento 2,0 %');
  assert.equal(textoRango(tabla.humedad, 12), 'Sin descuento hasta 13,0 %');
  assert.equal(textoRango(tabla.humedad, 17), 'Desde 15,1 % → descuento 3,5 %');
});
