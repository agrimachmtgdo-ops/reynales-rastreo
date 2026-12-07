import { test } from 'node:test';
import assert from 'node:assert/strict';
import { armarCastigos, avisoHumedad, ayudaRubro, castigoRubro, gradoMuestra, pesoLiquido, problemasMuestra, TABLA_SANTA_CRUZ } from '../src/lib/recepciones.ts';

const sc = TABLA_SANTA_CRUZ;

test('castigo = (valor − tolerancia) × relación, con tramos sumados', () => {
  assert.equal(castigoRubro([{ desde: 13, relacion: 1 }], 13.7), 0.7);
  assert.equal(castigoRubro([{ desde: 13, relacion: 1 }], 12.4), 0);
  assert.equal(castigoRubro([{ desde: 8, relacion: 0.5 }], 9), 0.5);
  assert.equal(castigoRubro([{ desde: 3, relacion: 0.5 }, { desde: 5, relacion: 1 }], 6), 2);
  assert.equal(castigoRubro([{ desde: 2, relacion: 0.125 }], 3.1), 0.14);
});

test('las 3 boletas de Santa Cruz cuadran al kilo', () => {
  const b1 = gradoMuestra(sc, { humedad: 13.7, impurezas: 0.4 })!;
  assert.equal(b1.grado, 99.3);
  assert.equal(pesoLiquido(50240, b1.grado).liquido, 49888);
  const b2 = gradoMuestra(sc, { humedad: 12.4, impurezas: 1.5 })!;
  assert.equal(b2.grado, 99.5);
  assert.equal(pesoLiquido(47710, b2.grado).liquido, 47471);
  const b3 = gradoMuestra(sc, { humedad: 12.4, impurezas: 1 })!;
  assert.equal(b3.grado, 100);
  assert.equal(pesoLiquido(48600, b3.grado).castigoKg, 0);
});

test('ejemplo del diseño: grado 95,90 y 23.246 kg', () => {
  const g = gradoMuestra(sc, { humedad: 15.2, impurezas: 2.4, danado: 9, inmaduro: 0.3, partido: 6 })!;
  assert.equal(g.grado, 95.9);
  assert.deepEqual(pesoLiquido(24240, g.grado), { liquido: 23246, castigoKg: 994 });
});

test('sobre el máximo, insectos u olor impiden aceptar sin condición', () => {
  const g = gradoMuestra(sc, { humedad: 12, impurezas: 1, danado: 27 })!;
  assert.deepEqual(g.sobreMaximo, ['danado']);
  assert.deepEqual(problemasMuestra(g, true, 'moho'), ['Dañado sobre su máximo', 'insectos vivos', 'olor a moho']);
  assert.equal(ayudaRubro(sc[2], 27)!.clase, 'rojo');
  assert.equal(ayudaRubro(sc[0], 15.2)!.texto, 'Castigo 2,20 (sobre 13,0)');
  assert.equal(ayudaRubro(sc[3], 0.3)!.texto, 'Sin castigo hasta 3,0');
});

test('sin tabla de castigos no hay grado; armarCastigos ordena por rubro', () => {
  assert.equal(gradoMuestra([], { humedad: 15 }), null);
  const t = armarCastigos([
    { rubro: 'impurezas', tramos: [{ desde: 1, relacion: 1 }], maximo: 15, obligatorio: true },
    { rubro: 'humedad', tramos: [{ desde: 13, relacion: 1 }], maximo: null, obligatorio: true },
  ]);
  assert.deepEqual(t.map((c) => c.rubro), ['humedad', 'impurezas']);
});

test('avisoHumedad: avisa sobre 13 % y hasta el máximo (sin secadora)', () => {
  assert.equal(avisoHumedad(sc, 13), null);
  assert.match(avisoHumedad(sc, 13.1) ?? '', /no tiene secadora/);
  assert.match(avisoHumedad(sc, 25) ?? '', /Solo es un aviso/);
  assert.equal(avisoHumedad(sc, 25.1), null);
  assert.equal(avisoHumedad(sc, null), null);
});
