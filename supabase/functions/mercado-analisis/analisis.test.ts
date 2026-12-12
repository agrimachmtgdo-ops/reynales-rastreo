// Pruebas del análisis: node --experimental-strip-types supabase/functions/mercado-analisis/analisis.test.ts
import { strict as assert } from 'node:assert';
import { cifrasCitadas, ESQUEMA, mensajeUsuario, MODELO, revisarAnalisis, SISTEMA, sistemaPara, VERSION_ANALISIS } from './analisis.ts';

const resumen = {
  hasta: '2026-11-28', ventana_desde: '2026-11-02', version: 2,
  ventana: [{ subpartida: '1208100000', fob_t: 488, cif_t: 497 }],
  lecturas: [{ subpartida: '1208100000', b: { fob_reynales: 483, cif_reynales: 493 } }],
  comparacion: [
    { subpartida: '1208100000', incoterm: 'CPT', lugar: 'Desaguadero (Perú)', lugar_id: 'pe', nuestro_precio: 510, precio_piso: 500,
      punto_comparacion: 'CIF', mercado: 497, comparable: 510, estado: 'ok' },
    { subpartida: '1208100000', incoterm: 'FCA', lugar: 'Planta Yacuiba', lugar_id: 'fab', nuestro_precio: 400, precio_piso: 395,
      punto_comparacion: 'FOB_FLETE', mercado: 488, comparable: 481, flete: { usd_t: 81 }, estado: 'ok' },
    { subpartida: '1208100000', incoterm: 'FCA', lugar: 'Puno', lugar_id: 'puno', nuestro_precio: 420, precio_piso: 410,
      punto_comparacion: 'FOB_FLETE', mercado: 488, comparable: null, estado: 'falta_tarifa' },
  ],
};

const bueno = {
  resumen: 'El FOB de la competencia quedó en 488 USD por tonelada y nuestro CPT de 510 está 2,6 % sobre el CIF de 497.',
  tendencia: 'baja',
  tendencia_detalle: 'Noviembre por debajo de octubre.',
  competidores: [{ marca: 'CAICO', incoterm: 'FCA', lugar: 'SANTA CRUZ', tipo_valor: 'FOB', precio_t: 498, comentario: 'Puesto en frontera.' }],
  sugerencias: [
    { incoterm: 'CPT', lugar: 'Desaguadero (Perú)', precio_lista: 999, punto_comparacion: 'FOB', referencia_mercado: 1,
      precio_minimo: 500.4, precio_maximo: 505.6, justificacion: 'CIF de la competencia 497.' },
    { incoterm: 'fca', lugar: 'planta yacuiba', precio_lista: 400, punto_comparacion: 'FOB_FLETE', referencia_mercado: 488,
      precio_minimo: 380, precio_maximo: 390, justificacion: 'FCA 400 + flete 81 = 481 frente a 488.' },
  ],
  lecturas: { a: 'Lista 510 frente al CIF 497.', b: 'FOB 483 frente a 488.' },
  riesgos: ['Pocas declaraciones de Reynales', '  '],
  confianza: 'media',
};

const a = revisarAnalisis(structuredClone(bueno), resumen);
assert.equal(a.sugerencias[0].precio_minimo, 500, 'redondea los precios');
assert.equal(a.sugerencias[0].precio_maximo, 506);
assert.equal(a.sugerencias[0].precio_lista, 510, 'la lista la pone el programa');
assert.equal(a.sugerencias[0].referencia_mercado, 497, 'la referencia la pone el programa');
assert.equal(a.sugerencias[0].punto_comparacion, 'CIF', 'el punto lo pone el programa');
assert.equal(a.sugerencias[0].lugar_id, 'pe', 'la sugerencia lleva el lugar');
assert.equal(a.sugerencias[1].incoterm, 'FCA', 'el Incoterm y el lugar se toman de la lista');
assert.equal(a.sugerencias[1].lugar, 'Planta Yacuiba');
assert.equal(a.sugerencias[1].precio_minimo, 395, 'nunca bajo el piso');
assert.equal(a.sugerencias[1].precio_maximo, 395);
assert.ok(a.riesgos.some((r) => /bajo el piso/.test(r)), 'avisa que subió el mínimo al piso');
assert.equal(a.riesgos[0], 'Pocas declaraciones de Reynales', 'quita riesgos vacíos');
assert.ok(!a.riesgos.some((r) => /no están en los datos/.test(r)), 'cifras citadas correctas no avisan');
assert.deepEqual(a.lecturas, { a: 'Lista 510 frente al CIF 497.', b: 'FOB 483 frente a 488.' });

// Sugerencia para un FCA sin tarifa: se quita y se avisa.
const sinTarifa = revisarAnalisis({ ...structuredClone(bueno), sugerencias: [
  { incoterm: 'FCA', lugar: 'Puno', precio_lista: 420, punto_comparacion: 'FOB_FLETE', referencia_mercado: 488,
    precio_minimo: 410, precio_maximo: 420, justificacion: 'x' }] }, resumen);
assert.equal(sinTarifa.sugerencias.length, 0, 'sin tarifa no hay sugerencia');
assert.ok(sinTarifa.riesgos.some((r) => /falta tarifa/.test(r)));

// Cifra inventada.
const inventada = revisarAnalisis({ ...structuredClone(bueno), resumen: bueno.resumen + ' La competencia llega a 560 en Lima.' }, resumen);
assert.ok(inventada.riesgos.some((r) => /no están en los datos \(560\)/.test(r)), 'avisa cifras que no están en los datos');

assert.deepEqual(cifrasCitadas('FCA 400 + flete 81 = 481; 1.250 t; 2,6 %; 497,5; año 2026'), [400, 481, 1250, 497.5]);

const mal = (cambio: Record<string, unknown>, motivo: RegExp, msg: string) =>
  assert.throws(() => revisarAnalisis({ ...structuredClone(bueno), ...cambio }, resumen), motivo, msg);
mal({ resumen: 'corto' }, /resumen/, 'resumen vacío');
mal({ tendencia: 'arriba' }, /Tendencia/, 'tendencia fuera de la lista');
mal({ confianza: 'total' }, /Confianza/, 'confianza fuera de la lista');
mal({ lecturas: null }, /lecturas/, 'faltan lecturas');
mal({ sugerencias: [{ ...bueno.sugerencias[0], incoterm: 'EXW' }] }, /no está en la lista/, 'precio que no está en la lista');
mal({ sugerencias: [{ ...bueno.sugerencias[0], precio_minimo: 520, precio_maximo: 500 }] }, /Rango/, 'mínimo mayor que máximo');
mal({ sugerencias: [{ ...bueno.sugerencias[0], precio_minimo: 5, precio_maximo: 9 }] }, /Rango/, 'precio por kilo en vez de tonelada');
mal({ sugerencias: [bueno.sugerencias[0], bueno.sugerencias[0]] }, /repetida/, 'sugerencia repetida');
mal({ competidores: null }, /listas/, 'faltan listas');
assert.throws(() => revisarAnalisis(null), /objeto/);

// El esquema exige todos los campos y no admite campos extra (requisito de las salidas estructuradas).
assert.equal(ESQUEMA.additionalProperties, false);
assert.deepEqual([...ESQUEMA.required].sort(), Object.keys(ESQUEMA.properties).sort());
for (const k of ['sugerencias', 'competidores'] as const) {
  const it = ESQUEMA.properties[k].items;
  assert.equal(it.additionalProperties, false);
  assert.deepEqual([...it.required].sort(), Object.keys(it.properties).sort());
}
assert.deepEqual([...ESQUEMA.properties.lecturas.required].sort(), ['a', 'b']);

const m = mensajeUsuario({ ...resumen, marcas: [{ marca: 'X'.repeat(500) }] });
assert.match(m, /hasta el 2026-11-28/);
assert.match(m, /<datos>[\s\S]*"fob_t":488[\s\S]*<\/datos>/, 'los datos van marcados');
assert.ok(!m.includes('X'.repeat(200)), 'recorta textos largos de los datos');
assert.match(SISTEMA, /No inventes cifras/);
assert.match(SISTEMA, /una persona decide/);
assert.match(SISTEMA, /Nunca se le suma flete a un precio de la SUNAT/);
assert.match(SISTEMA, /Nunca bajes de "precio_piso"/);
assert.equal(MODELO, 'claude-opus-5-5');
assert.equal(VERSION_ANALISIS, 2);

console.log('✔ análisis de mercado: todas las pruebas pasaron');

// Fase 0 B: el nombre de la empresa sale de la tabla empresa, no está fijo en las instrucciones.
assert.ok(!SISTEMA.includes('Reynales'), 'las instrucciones no traen el nombre fijo');
assert.ok(sistemaPara('Industrias Reynales').includes('Eres analista de mercado de Industrias Reynales'), 'pone el nombre de la base');
assert.ok(sistemaPara('  ').includes('Eres analista de mercado de la empresa') && !sistemaPara(null).includes('{{empresa}}'), 'sin nombre: «la empresa»');
