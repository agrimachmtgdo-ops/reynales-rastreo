// Pruebas del análisis: node --experimental-strip-types supabase/functions/mercado-analisis/analisis.test.ts
import { strict as assert } from 'node:assert';
import { cifrasCitadas, COMPARACIONES_POR_DIA, costoEstimado, ESQUEMA, ESQUEMA_PRODUCTOS, fechaValida, mensajeProductos, mensajeUsuario, MODELO, MODELOS_COMPARACION, PRECIOS_USD_MTOK, revisarAnalisis, revisarProductos, SISTEMA, SISTEMA_PRODUCTOS, sumarCostos, tokensDe, VERSION_ANALISIS, MARCA_EMPRESA, sistemaPara } from './analisis.ts';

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
assert.deepEqual(cifrasCitadas('maní a 1.850 USD/t, ajonjolí 2.400, 2030,5 y 7.000'), [1850, 2400, 2030.5, 7000], 'sin años');
assert.deepEqual(cifrasCitadas('el Perú importó 12.345 t y 250000 t'), [12345, 250000], 'también las toneladas grandes');
assert.deepEqual(cifrasCitadas('subpartida 1202.42.00.00 y 0713.33.91'), [], 'los códigos de subpartida no son cifras');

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
assert.ok(!('productos' in ESQUEMA.properties), 'la consulta de soya no trae las secciones por producto');
assert.equal(ESQUEMA_PRODUCTOS.additionalProperties, false);
assert.deepEqual([...ESQUEMA_PRODUCTOS.required].sort(), Object.keys(ESQUEMA_PRODUCTOS.properties).sort());
assert.equal(ESQUEMA_PRODUCTOS.properties.productos.items.additionalProperties, false);
assert.deepEqual([...ESQUEMA_PRODUCTOS.properties.productos.items.required].sort(),
  Object.keys(ESQUEMA_PRODUCTOS.properties.productos.items.properties).sort());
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

// ---- Secciones por producto (versión 3, segunda consulta) ----
const productos = [
  { subpartida: '1202420000', producto: 'Maní', planta: 'Monteagudo',
    actual: { toneladas: 75, declaraciones: 5, fob_t: 1171, cif_t: 1212, series_dudosas: 1 },
    nuestras: { toneladas: 10, declaraciones: 1, fob_t: 1200, cif_t: 1200 },
    sin_nuestras: { toneladas: 65, declaraciones: 4, fob_t: 1167, cif_t: 1214 },
    anterior: { toneladas: 10, fob_t: 1100, cif_t: 1100 },
    importadores: [{ nombre: 'ALFA SAC', toneladas: 50, participacion_pct: 66.7, fob_t: 1140, es_cliente: false },
      { nombre: 'EPSILON S.A.C.', toneladas: 10, participacion_pct: 13.3, fob_t: null, es_cliente: true, toneladas_nuestras: 10 },
      { nombre: 'BETA SAC', toneladas: 10, participacion_pct: 13.3, fob_t: 1300, es_cliente: true },
      { nombre: 'OMEGA', toneladas: 1, participacion_pct: 1, fob_t: null, es_cliente: false }],
    paises_origen: [{ pais: 'AR', toneladas: 30, participacion_pct: 40, fob_t: 1100 }, { pais: 'BO', toneladas: 40, participacion_pct: 53.3, fob_t: 1233 }],
    bolivia: { aparece: true, toneladas: 40, participacion_pct: 53.3, fob_t: 1225, toneladas_nuestras: 10 },
    bolivia_sin_nuestras: { aparece: true, toneladas: 30, participacion_pct: 40, fob_t: 1233 },
    punto_comparacion: { aduana: '262', nombre: 'Desaguadero', motivo: 'x', fob_t: 1233, cif_t: 1262 } },
  { subpartida: '0713339100', producto: 'Poroto negro', planta: 'Monteagudo', actual: { toneladas: 0, declaraciones: 0, fob_t: null, cif_t: null },
    bolivia: { aparece: false, toneladas: 0 }, punto_comparacion: null },
];
const ventana = { semanas: 4, desde: '2026-11-02', hasta: '2026-11-28' };
const seccionMani = { subpartida: '1202.42.00.00', comentario: 'El Perú importó 75 t de maní, 10 t nuestras; sin ellas, 1.167 USD/t FOB y 1.214 CIF; ALFA SAC compró 50 t.',
  bolivia: 'Sin nuestras ventas, Bolivia aportó 30 t (40 %) a 1.233 USD/t FOB.', punto_comparacion: 'Desaguadero, con FOB de 1.233.',
  oportunidad: 'ALFA SAC compra a Argentina a 1.100 USD/t.' };
const crudoP = { resumen: 'El maní boliviano entra por Desaguadero a 1.233 USD/t.', productos: [seccionMani], riesgos: ['Muestra chica.'] };
const sp = revisarProductos(structuredClone(crudoP), productos, ventana);
assert.equal(sp.productos.length, 2, 'una sección por producto de los datos');
const pm = sp.productos[0];
assert.equal(pm.subpartida, '1202420000', 'la subpartida se normaliza');
assert.equal(pm.toneladas, 75, 'las cifras salen de los datos');
assert.equal(pm.fob_t, 1171);
assert.equal(pm.toneladas_nuestras, 10, 'nuestras ventas van aparte');
assert.equal(pm.fob_t_sin_nuestras, 1167);
assert.equal(pm.toneladas_anterior, 10);
assert.equal(pm.desde, '2026-11-02', 'la sección lleva su ventana');
assert.equal(pm.hasta, '2026-11-28');
assert.equal(pm.importadores.length, 3, 'hasta 3 importadores');
assert.equal(pm.importadores[1].es_cliente, true, 'marca a nuestros clientes');
assert.deepEqual(pm.bolivia, { aparece: true, toneladas: 40, participacion_pct: 53.3, fob_t: 1225, toneladas_nuestras: 10 });
assert.deepEqual(pm.bolivia_sin_nuestras, { aparece: true, toneladas: 30, participacion_pct: 40, fob_t: 1233 });
assert.equal(pm.punto_comparacion?.nombre, 'Desaguadero', 'el punto de comparación sale de los datos');
assert.match(pm.comentario_bolivia, /30 t/);
assert.equal(sp.resumen, crudoP.resumen);
assert.equal(sp.productos[1].comentario, '', 'producto sin sección: solo cifras');
assert.equal(sp.avisos[0], 'Muestra chica.', 'los riesgos de la IA van primero');
assert.ok(sp.avisos.some((r) => /Falta el comentario de Poroto negro/.test(r)), 'avisa el producto sin comentario');
assert.ok(!sp.avisos.some((r) => /no están en sus datos/.test(r)), 'las cifras de cada producto se reconocen');

// Una sección repetida no anula nada: queda la primera y se avisa.
const rep = revisarProductos({ ...crudoP, productos: [seccionMani, { ...seccionMani, comentario: 'Otra.' }] }, productos, ventana);
assert.equal(rep.productos[0].comentario, seccionMani.comentario, 'queda la primera sección');
assert.ok(rep.avisos.some((r) => /repitió la sección de Maní; se usó la primera/.test(r)));
// Una sección de un producto que no está se quita.
const ajena = revisarProductos({ ...crudoP, productos: [seccionMani, { ...seccionMani, subpartida: '2305000000' }] }, productos, ventana);
assert.ok(ajena.avisos.some((r) => /no está en los datos \(2305000000\)/.test(r)));
// Respuesta que no sirve o consulta fallida: solo cifras.
for (const crudo of [null, { productos: null }, 'x']) {
  const solo = revisarProductos(crudo, productos, ventana);
  assert.equal(solo.productos.length, 2, 'sin respuesta útil, igual muestra las cifras');
  assert.equal(solo.productos[0].toneladas, 75);
  assert.equal(solo.productos[0].comentario, '');
}
assert.ok(revisarProductos({ productos: null }, productos).avisos.some((r) => /solo sus cifras/.test(r)));
assert.deepEqual(revisarProductos(crudoP, []).productos, [], 'sin datos de productos no hay secciones');

// Las cifras de cada sección se comparan solo con las de SU producto.
const otroProducto = [...productos, { subpartida: '1207409000', producto: 'Ajonjolí', actual: { toneladas: 300, declaraciones: 3, fob_t: 1950, cif_t: 2010 } }];
const cruzada = revisarProductos({ ...crudoP, productos: [{ ...seccionMani, oportunidad: 'Se podría vender a 1.950 USD/t.' }] }, otroProducto, ventana);
assert.ok(cruzada.avisos.some((r) => /Revisar Maní: .*\(1950\)/.test(r)), 'una cifra de otro producto no vale para el maní');
const grande = revisarProductos({ ...crudoP, productos: [{ ...seccionMani, comentario: 'El Perú importó 12.500 t de maní.' }] }, productos, ventana);
assert.ok(grande.avisos.some((r) => /\(12500\)/.test(r)), 'las toneladas grandes también se revisan');
// Un cliente nuestro presentado como oportunidad.
const cliente = revisarProductos({ ...crudoP, productos: [{ ...seccionMani, oportunidad: 'Ofrecerle a Epsilon SAC, que compra mucho.' }] }, productos, ventana);
assert.ok(cliente.avisos.some((r) => /oportunidad nombra a un cliente nuestro \(EPSILON S.A.C.\)/.test(r)));
assert.ok(!sp.avisos.some((r) => /cliente nuestro/.test(r)), 'ALFA no es cliente');

const mp = mensajeProductos(productos, ventana);
assert.match(mp, /del 2026-11-02 al 2026-11-28/);
assert.match(mp, /<datos>[\s\S]*"bolivia_sin_nuestras"[\s\S]*<\/datos>/);
assert.ok(!mensajeUsuario({ ...resumen, productos }).includes('Monteagudo"'), 'la consulta de soya no lleva los productos');
assert.match(SISTEMA_PRODUCTOS, /Nunca supongas Desaguadero/);
assert.match(SISTEMA_PRODUCTOS, /Bolivia aparece como origen sin contar nuestras ventas/);
assert.match(SISTEMA_PRODUCTOS, /"es_cliente": true/);
assert.match(SISTEMA_PRODUCTOS, /No inventes cifras/);
assert.ok(!/"productos"/.test(SISTEMA), 'la consulta de soya no pide secciones por producto');

// ---- Costo estimado ----
const p = PRECIOS_USD_MTOK[MODELO];
assert.deepEqual(p, { entrada: 4, salida: 20, cache_lectura: 0.2, cache_escritura: 5 });
const c1 = costoEstimado({ input_tokens: 20000, output_tokens: 5000 }, MODELO, MODELO);
assert.equal(c1.costo_usd, 0.18, '20.000 × 4 + 5.000 × 20 por millón = 0,18 USD');
assert.ok(c1.completo);
const c2 = costoEstimado({ input_tokens: 1000, output_tokens: 0, cache_read_input_tokens: 100000, cache_creation_input_tokens: 10000 },
  MODELO, `${MODELO}-x`);
assert.equal(c2.costo_usd, 0.074, 'caché: lectura 0,2 y escritura 5 por millón; el modelo con sufijo usa el mismo precio');
// Respaldo automático a un modelo con precio conocido (Opus 5): costo completo.
const usoRespaldo = (modelo: string) => ({ input_tokens: 9, output_tokens: 9, iterations: [
  { type: 'message', input_tokens: 20000, output_tokens: 0 },
  { type: 'fallback_message', model: modelo, input_tokens: 20000, output_tokens: 5000 }] });
const c3 = costoEstimado(usoRespaldo('claude-opus-5'), MODELO, 'claude-opus-5', {}, 'soya');
assert.equal(c3.intentos.length, 2, 'cuenta cada intento');
assert.equal(c3.intentos[0].modelo, MODELO);
assert.equal(c3.intentos[0].consulta, 'soya');
assert.equal(c3.costo_usd, 0.305, '0,08 del intento negado + 20.000 × 5 + 5.000 × 25 del respaldo');
assert.ok(c3.completo);
assert.ok(costoEstimado(usoRespaldo('claude-opus-4-8'), MODELO, 'claude-opus-4-8').completo, 'Opus 4.8 también tiene precio');
// Respaldo a un modelo sin precio: costo vacío e incompleto (nunca un costo parcial como si fuera el total).
const c4 = costoEstimado(usoRespaldo('otro-modelo'), MODELO, 'otro-modelo');
assert.equal(c4.costo_usd, null, 'sin el precio de un intento, sin costo total');
assert.equal(c4.completo, false);
assert.equal(c4.costo_parcial_usd, 0.08, 'queda la parte con precio como referencia');
assert.equal(costoEstimado({ input_tokens: 10, output_tokens: 10 }, 'otro', 'otro').costo_usd, null, 'sin precio: sin costo');
assert.ok(costoEstimado({ input_tokens: 0, output_tokens: 0 }, 'otro', 'otro').completo, 'sin tokens no falta nada');
// Dos consultas: se suman; basta una incompleta para que el total quede incompleto.
const suma = sumarCostos([c1, c3]);
assert.equal(suma.costo_usd, 0.485);
assert.equal(suma.intentos.length, 3);
assert.deepEqual(tokensDe(suma), { entrada: 60000, salida: 10000 });
const sumaInc = sumarCostos([c1, c4, null]);
assert.equal(sumaInc.costo_usd, null);
assert.equal(sumaInc.completo, false);
assert.equal(sumaInc.costo_parcial_usd, 0.26);

// ---- Comparación de modelos: lista cerrada con precios en el código ----
assert.deepEqual(Object.keys(MODELOS_COMPARACION).sort(), ['claude-haiku-5-5', 'claude-sonnet-5-5']);
assert.ok(!(MODELO in MODELOS_COMPARACION), 'el modelo de producción no se compara consigo mismo');
const son = costoEstimado({ input_tokens: 20000, output_tokens: 5000 }, 'claude-sonnet-5-5', 'claude-sonnet-5-5',
  { 'claude-sonnet-5-5': MODELOS_COMPARACION['claude-sonnet-5-5'] });
assert.equal(son.costo_usd, 0.09, 'Sonnet 5.5: 2 y 10 por millón');
const hai = MODELOS_COMPARACION['claude-haiku-5-5'];
assert.equal(costoEstimado({ input_tokens: 20000, output_tokens: 5000 }, 'claude-haiku-5-5', 'claude-haiku-5-5',
  { 'claude-haiku-5-5': hai }).costo_usd, 0.0045, 'Haiku 5.5: 0,10 y 0,50 por millón');
assert.equal(costoEstimado({ input_tokens: 200000, output_tokens: 10000 }, 'claude-haiku-5-5', 'claude-haiku-5-5',
  { 'claude-haiku-5-5': hai }).costo_usd, 0.125, 'Haiku 5.5 por encima de 100.000 tokens: 0,50 y 2,50');
assert.ok(COMPARACIONES_POR_DIA >= 1 && COMPARACIONES_POR_DIA <= 3, 'límite diario chico');

assert.ok(fechaValida('2026-11-28'));
assert.ok(!fechaValida('2026-02-30') && !fechaValida('28/11/2026') && !fechaValida(20261128) && !fechaValida("2026-11-28' or 1=1"));

// Fase 0 B: el nombre de la empresa sale de la tabla empresa, no está fijo en las instrucciones.
for (const inst of [SISTEMA, SISTEMA_PRODUCTOS]) {
  assert.ok(!inst.includes('Reynales'), 'las instrucciones no traen el nombre fijo');
  assert.ok(inst.includes(MARCA_EMPRESA));
  const con = sistemaPara('Industrias Reynales', inst);
  assert.ok(con.includes('(Industrias Reynales y relacionadas)') && !con.includes(MARCA_EMPRESA), 'pone el nombre de la base');
  const sin = sistemaPara('  ', inst);
  assert.ok(sin.includes('(la empresa y relacionadas)') && !sistemaPara(null, inst).includes(MARCA_EMPRESA), 'sin nombre: «la empresa»');
}
assert.equal(sistemaPara('X'), sistemaPara('X', SISTEMA));

console.log('✔ análisis de mercado: todas las pruebas pasaron');
