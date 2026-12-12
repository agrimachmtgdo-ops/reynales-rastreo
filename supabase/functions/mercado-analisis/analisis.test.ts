// Pruebas del análisis: node --experimental-strip-types supabase/functions/mercado-analisis/analisis.test.ts
import { strict as assert } from 'node:assert';
import { cifrasCitadas, costoEstimado, ESQUEMA, leerPrecios, mensajeUsuario, MODELO, modeloValido, PRECIOS_USD_MTOK, revisarAnalisis,
  SISTEMA, VERSION_ANALISIS } from './analisis.ts';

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
assert.deepEqual(cifrasCitadas('maní a 1.850 USD/t, ajonjolí 2.400, 2030,5 y 7.000'), [1850, 2400, 2030.5], 'hasta 5.000 USD/t, sin años');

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
for (const k of ['sugerencias', 'competidores', 'productos'] as const) {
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
assert.equal(VERSION_ANALISIS, 3);

// ---- Secciones por producto (versión 3) ----
const productos = [
  { subpartida: '1202420000', producto: 'Maní', planta: 'Monteagudo',
    actual: { toneladas: 65, declaraciones: 4, fob_t: 1167, cif_t: 1214, series_dudosas: 1 },
    anterior: { toneladas: 10, fob_t: 1100, cif_t: 1100 },
    importadores: [{ nombre: 'ALFA SAC', toneladas: 50, participacion_pct: 76.9, fob_t: 1140 }, { nombre: 'BETA SAC', toneladas: 10, participacion_pct: 15.4, fob_t: 1300 },
      { nombre: 'GAMA', toneladas: 5, participacion_pct: 7.7, fob_t: null }, { nombre: 'OMEGA', toneladas: 1, participacion_pct: 1, fob_t: null }],
    paises_origen: [{ pais: 'AR', toneladas: 30, participacion_pct: 46.2, fob_t: 1100 }, { pais: 'BO', toneladas: 30, participacion_pct: 46.2, fob_t: 1233 }],
    bolivia: { aparece: true, toneladas: 30, participacion_pct: 46.2, fob_t: 1233 },
    punto_comparacion: { aduana: '262', nombre: 'Desaguadero', motivo: 'x', fob_t: 1233, cif_t: 1262 } },
  { subpartida: '0713339100', producto: 'Poroto negro', planta: 'Monteagudo', actual: { toneladas: 0, declaraciones: 0, fob_t: null, cif_t: null },
    bolivia: { aparece: false, toneladas: 0 }, punto_comparacion: null },
];
const resumen3 = { ...resumen, productos };
const seccionMani = { subpartida: '1202.42.00.00', comentario: 'El Perú importó 65 t de maní a 1.167 USD/t FOB y 1.214 CIF; ALFA SAC compró 50 t.',
  bolivia: 'Bolivia aportó 30 t (46,2 %) a 1.233 USD/t FOB.', punto_comparacion: 'Desaguadero, con FOB de 1.233.',
  oportunidad: 'ALFA SAC compra a Argentina a 1.100 USD/t.' };
const con = revisarAnalisis({ ...structuredClone(bueno), productos: [seccionMani] }, resumen3);
assert.equal(con.productos.length, 2, 'una sección por producto de los datos');
const pm = con.productos[0];
assert.equal(pm.subpartida, '1202420000', 'la subpartida se normaliza');
assert.equal(pm.toneladas, 65, 'las cifras salen de los datos');
assert.equal(pm.fob_t, 1167);
assert.equal(pm.cif_t, 1214);
assert.equal(pm.toneladas_anterior, 10);
assert.equal(pm.importadores.length, 3, 'hasta 3 importadores');
assert.deepEqual(pm.bolivia, { aparece: true, toneladas: 30, participacion_pct: 46.2, fob_t: 1233 });
assert.equal(pm.punto_comparacion?.nombre, 'Desaguadero', 'el punto de comparación sale de los datos');
assert.match(pm.comentario_bolivia, /30 t/);
assert.equal(con.productos[1].comentario, '', 'producto sin sección: solo cifras');
assert.ok(con.riesgos.some((r) => /Falta el comentario de Poroto negro/.test(r)), 'avisa el producto sin comentario');
assert.ok(!con.riesgos.some((r) => /no están en los datos \(/.test(r)), 'las cifras de los productos se reconocen');

const ajena = revisarAnalisis({ ...structuredClone(bueno), productos: [seccionMani, { ...seccionMani, subpartida: '2305000000' }] }, resumen3);
assert.ok(ajena.riesgos.some((r) => /no está en los datos \(2305000000\)/.test(r)), 'quita una sección de un producto que no está');
const inventadaP = revisarAnalisis({ ...structuredClone(bueno), productos: [{ ...seccionMani, oportunidad: 'Se podría vender a 1.950 USD/t.' }] }, resumen3);
assert.ok(inventadaP.riesgos.some((r) => /no están en los datos \(1950\)/.test(r)), 'revisa las cifras de las secciones');
assert.throws(() => revisarAnalisis({ ...structuredClone(bueno), productos: [seccionMani, seccionMani] }, resumen3), /repetida/);
assert.throws(() => revisarAnalisis({ ...structuredClone(bueno), productos: null }, resumen3), /secciones por producto/);
assert.deepEqual(revisarAnalisis({ ...structuredClone(bueno), productos: [seccionMani] }, resumen).productos, [],
  'sin datos de productos (migración sin aplicar) no hay secciones');
assert.match(SISTEMA, /Monteagudo/);
assert.match(SISTEMA, /Nunca supongas Desaguadero/);
assert.match(SISTEMA, /Bolivia aparece como origen/);

// ---- Costo estimado ----
const p = PRECIOS_USD_MTOK[MODELO];
assert.deepEqual(p, { entrada: 4, salida: 20, cache_lectura: 0.2, cache_escritura: 5 });
const c1 = costoEstimado({ input_tokens: 20000, output_tokens: 5000 }, MODELO, MODELO);
assert.equal(c1.costo_usd, 0.18, '20.000 × 4 + 5.000 × 20 por millón = 0,18 USD');
assert.ok(c1.completo);
const c2 = costoEstimado({ input_tokens: 1000, output_tokens: 0, cache_read_input_tokens: 100000, cache_creation_input_tokens: 10000 },
  MODELO, `${MODELO}-x`);
assert.equal(c2.costo_usd, 0.074, 'caché: lectura 0,2 y escritura 5 por millón; el modelo con sufijo usa el mismo precio');
// Respaldo automático: el intento que se negó y el del modelo de respaldo (sin precio conocido).
const usoRespaldo = { input_tokens: 9, output_tokens: 9, iterations: [
  { type: 'message', input_tokens: 20000, output_tokens: 0 },
  { type: 'fallback_message', model: 'otro-modelo', input_tokens: 20000, output_tokens: 5000 }] };
const c3 = costoEstimado(usoRespaldo, MODELO, 'otro-modelo');
assert.equal(c3.intentos.length, 2, 'cuenta cada intento');
assert.equal(c3.intentos[0].modelo, MODELO);
assert.equal(c3.costo_usd, 0.08, 'solo el intento con precio conocido');
assert.equal(c3.completo, false, 'avisa que falta el precio del modelo de respaldo');
const c4 = costoEstimado(usoRespaldo, MODELO, 'otro-modelo', { 'otro-modelo': { entrada: 1, salida: 5 } });
assert.equal(c4.costo_usd, 0.125, 'con el precio del respaldo el costo queda completo');
assert.ok(costoEstimado({ input_tokens: 10, output_tokens: 10 }, 'otro', 'otro').costo_usd === null, 'sin precio: sin costo');
assert.deepEqual(leerPrecios({ entrada: 1, salida: 5, cache_lectura: 'x' }), { entrada: 1, salida: 5 });
assert.equal(leerPrecios({ entrada: -1, salida: 5 }), null);
assert.ok(modeloValido('modelo-alternativo-1'));
assert.ok(!modeloValido('Modelo; drop') && !modeloValido('') && !modeloValido(5));

console.log('✔ análisis de mercado: todas las pruebas pasaron');
