// Precios → Mercado (M1): estado de la lectura de la SUNAT y su aviso.
import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import {
  barrasSemanas, comparacionDeSugerencia, detalleComparacion, filasMarcas, leerEstadoMercado, leerResumenMercado, nombreMarca, normalizarLugar,
  lineaSeccion, nombrePaisSunat, ordenIncoterm, parrafos, textoAvisoMercado, textoCosto, textoPct, textoSemana, tituloComparacion,
  type SeccionProductoMercado,
} from '../src/lib/mercado.ts';

test('lee el estado que devuelve estado_mercado()', () => {
  const e = leerEstadoMercado({ ultima_lectura: { leido_en: '2026-12-08T16:00:00Z', ok: true, archivo: 'mb30061226.zip', mensaje: null },
    ultima_lectura_ok: '2026-12-08T16:00:00Z', ultima_semana: '30061226', declaraciones: '42', desde: '2026-10-12', hasta: '2026-12-06', alerta: false });
  assert.equal(e?.declaraciones, 42);
  assert.equal(e?.ultima_lectura?.ok, true);
  assert.equal(leerEstadoMercado(null), null, 'sin permiso la función no devuelve nada');
});

test('semana de la SUNAT en texto', () => {
  assert.equal(textoSemana('23291126'), '23 al 29/11/2026');
  assert.equal(textoSemana(null), '');
  assert.equal(textoSemana('abc'), '');
});

test('aviso solo cuando hay alerta, con el motivo', () => {
  const base = { ultima_lectura_ok: null, ultima_semana: '23291126', declaraciones: 0, desde: null, hasta: null };
  assert.equal(textoAvisoMercado({ ...base, ultima_lectura: null, alerta: false }), null);
  const fallo = textoAvisoMercado({ ...base, alerta: true,
    ultima_lectura: { leido_en: '', ok: false, archivo: null, mensaje: 'Aduanet respondió 503.' } });
  assert.match(fallo!.titulo, /Falló/);
  assert.match(fallo!.detalle, /Aduanet respondió 503/);
  assert.match(fallo!.detalle, /23 al 29\/11\/2026/);
  const atraso = textoAvisoMercado({ ...base, alerta: true,
    ultima_lectura: { leido_en: '', ok: true, archivo: 'mb23291126.zip', mensaje: null } });
  assert.match(atraso!.titulo, /No hay datos nuevos/);
});

// ---- M3: pestaña Mercado ----

const crudo = {
  hay_datos: true, hasta: '2026-11-28', ventana_desde: '2026-11-02',
  parametros: { semanas: 8, ventana_semanas: 4, umbral_aviso: 5 },
  subpartidas: [{ subpartida: '1208100000', nombre: 'Harina de soya', producto_id: 'p1' }],
  semanas: [
    { subpartida: '1208100000', semana: '2026-10-26', toneladas: 1164, fob_t_mercado: 543.48 },
    { subpartida: '1208100000', semana: '2026-10-19', toneladas: 955, fob_t_mercado: 488.4 },
    { subpartida: '1208100000', semana: '2026-11-02', toneladas: 1014, fob_t_mercado: 498.12 },
    { subpartida: '1208100000', semana: '2026-11-09', toneladas: 746.3, fob_t_mercado: 464.61 },
    { subpartida: '1201900000', semana: '2026-11-09', toneladas: 10, fob_t_mercado: 400 },
  ],
  ventana: [{ subpartida: '1208100000', toneladas: 4303.1, fob_t: 477.77, cif_t: 487.23, fca_competencia_t: 488.28 }],
  marcas: [
    { subpartida: '1208100000', marca: 'CAICO', incoterm: 'FCA', lugar: 'SANTA CRUZ', propia: false, items: 13, toneladas: 956, precio_t: 495.31, ultima_fecha: '2026-11-26' },
    { subpartida: '1208100000', marca: 'CAICO', incoterm: 'FCA', lugar: 'SANTA CRUZ BOLIVIA', propia: false, items: 2, toneladas: 261, precio_t: 492.22, ultima_fecha: '2026-11-24' },
    { subpartida: '1208100000', marca: 'REYNALES', incoterm: 'CPT', lugar: 'DESAGUADERO', propia: true, items: 2, toneladas: 203, precio_t: 483.1, ultima_fecha: '2026-11-27' },
    { subpartida: '1208100000', marca: 'REYNALES', incoterm: 'CPT', lugar: 'DESAGUADEROPERU', propia: true, items: 1, toneladas: 58, precio_t: 483.1, ultima_fecha: '2026-11-27' },
    { subpartida: '1208100000', marca: 'SIN MARCA', incoterm: 'FCA', lugar: 'SANTA CRUZ', propia: false, items: 11, toneladas: 319, precio_t: 440, ultima_fecha: '2026-11-25' },
    { subpartida: '1208100000', marca: 'R TRADING', incoterm: 'CPT', lugar: 'LIMA', propia: false, items: 15, toneladas: 390.6, precio_t: 404.2, ultima_fecha: '2026-11-23' },
    { subpartida: '1208100000', marca: 'INCER SRL', incoterm: 'FCA', lugar: 'SANTA CRUZ', propia: false, items: 1, toneladas: 29, precio_t: 405, ultima_fecha: '2026-11-12' },
  ],
  importadores: [], comparacion: [{ subpartida: '1208100000', producto: 'Harina Integral', incoterm: 'FOB', nuestro_precio: '505', frente_a: 'FOB de mercado', mercado: 477.77, diferencia_pct: 5.7, aviso: true }],
  dudosos: { series: 0, items: 0 },
};

test('lee el resumen del mercado', () => {
  const r = leerResumenMercado(crudo)!;
  assert.equal(r.ventanaSemanas, 4);
  assert.equal(r.comparacion[0].nuestro_precio, 505, 'convierte texto a número');
  assert.equal(leerResumenMercado({ hay_datos: false }), null, 'sin datos');
  assert.equal(leerResumenMercado(null), null, 'sin permiso');
});

test('une lugares escritos distinto y nombres de marca', () => {
  assert.equal(normalizarLugar('SANTA CRUZ BOLIVIA'), 'Santa Cruz');
  assert.equal(normalizarLugar('DESAGUADEROPERU'), 'Desaguadero');
  assert.equal(normalizarLugar('  el alto  '), 'El Alto');
  assert.equal(normalizarLugar(''), 'Sin lugar');
  assert.equal(nombreMarca('S/M.'), 'SIN MARCA');
  assert.equal(nombreMarca('caico'), 'CAICO');
});

test('competencia por marca: Reynales primero, une filas, marca otro destino y a quién vigilar', () => {
  const f = filasMarcas(leerResumenMercado(crudo)!, '1208100000');
  assert.equal(f[0].marca, 'REYNALES');
  assert.equal(f[0].toneladas, 261, 'une Desaguadero y DesaguaderoPeru');
  const caico = f.find((x) => x.marca === 'CAICO')!;
  assert.equal(caico.toneladas, 1217);
  assert.equal(caico.precio_t, 494.65, 'promedio ponderado por toneladas');
  assert.equal(f.filter((x) => x.marca === 'CAICO').length, 1);
  assert.equal(f.find((x) => x.marca === 'R TRADING')!.otroDestino, true);
  assert.equal(f.find((x) => x.marca === 'SIN MARCA')!.vigilar, true, '440 frente a 488: más del 5 % abajo');
  assert.equal(f.find((x) => x.marca === 'INCER SRL')!.vigilar, false, 'menos de 100 t no se vigila');
  assert.equal(caico.vigilar, false);
});

test('barras por semana: orden, ventana, atípica y línea de nuestra lista', () => {
  const { barras, lineaRef } = barrasSemanas(leerResumenMercado(crudo)!, '1208100000', 505);
  assert.deepEqual(barras.map((b) => b.semana), ['2026-10-19', '2026-10-26', '2026-11-02', '2026-11-09']);
  assert.deepEqual(barras.map((b) => b.enVentana), [false, false, true, true]);
  assert.equal(barras[1].atipica, true, '543 se aleja más del 8 % de la mediana');
  assert.equal(barras[3].atipica, false);
  assert.ok(barras.every((b) => b.alto > 0 && b.alto <= 100));
  assert.ok(lineaRef! > barras[2].alto, 'la lista 505 queda sobre la barra de 498');
  assert.deepEqual(barrasSemanas(leerResumenMercado(crudo)!, '0000000000', null), { barras: [], lineaRef: null });
});

test('textos de apoyo', () => {
  assert.equal(textoPct(5.7), '+5,7 %');
  assert.equal(textoPct(-18.1), '−18,1 %');
  assert.equal(textoPct(null), '—');
  assert.deepEqual(['FCA', 'XYZ', 'CPT', 'FOB'].sort(ordenIncoterm), ['CPT', 'FOB', 'FCA', 'XYZ']);
  assert.equal(parrafos('Uno. Dos. Tres. Cuatro.').length, 2);
  assert.deepEqual(parrafos(null), []);
});

const crudoV2 = {
  hay_datos: true, version: 2, desde: '2026-10-05', hasta: '2026-11-28', ventana_desde: '2026-11-02',
  parametros: { ventana_semanas: 4, umbral_aviso: 5, atipico_pct: 20, desfase: 'Las declaraciones de la SUNAT reflejan precios pactados 2 a 6 semanas antes.' },
  subpartidas: [{ subpartida: '1208100000', nombre: 'Harina de soya', producto_id: 'p1' }],
  semanas: [], importadores: [],
  ventana: [{ subpartida: '1208100000', toneladas: 3742, fob_t: 488, cif_t: 497, fob_mediana: 490, propia_toneladas: 261, propia_fob_t: 483, propia_cif_t: 493 }],
  marcas: [
    { subpartida: '1208100000', marca: 'CAICO', incoterm: 'FCA', lugar: 'SANTA CRUZ', grupo: 'competencia', propia: false, items: 3, toneladas: 300, precio_t: 495, ultima_fecha: '2026-11-26' },
    { subpartida: '1208100000', marca: 'SIN MARCA', incoterm: 'FCA', lugar: 'SANTA CRUZ', grupo: 'competencia', propia: false, items: 3, toneladas: 300, precio_t: 440, ultima_fecha: '2026-11-25' },
    { subpartida: '1208100000', marca: 'R TRADING', incoterm: 'CPT', lugar: 'LIMA', grupo: 'otro_destino', propia: false, items: 3, toneladas: 390, precio_t: 404, ultima_fecha: '2026-11-23' },
    { subpartida: '1208100000', marca: 'XYZ', incoterm: 'FCA', lugar: 'SANTA CRUZ', grupo: 'atipico', propia: false, items: 1, toneladas: 150, precio_t: 700, ultima_fecha: '2026-11-23' },
  ],
  comparacion: [
    { subpartida: '1208100000', producto: 'Harina', incoterm: 'CPT', lugar_id: 'pe', lugar: 'Desaguadero (Perú)', pais: 'PE', nuestro_precio: 510, precio_piso: 500,
      punto_comparacion: 'CIF', frente_a: 'CIF', flete: null, comparable: 510, mercado: 497, mercado_mediana: 499, diferencia_pct: 2.6, estado: 'ok', aviso: false },
    { subpartida: '1208100000', producto: 'Harina', incoterm: 'FCA', lugar_id: 'fab', lugar: 'Planta Yacuiba', pais: 'BO', nuestro_precio: 400, precio_piso: 395,
      punto_comparacion: 'FOB_FLETE', frente_a: 'FOB', flete: { usd_t: 80.53, tarifa: 48.6, tarifa_tipo: 'bolsa', tipo_cambio: 12.07 }, comparable: 480.53,
      mercado: 488, diferencia_pct: -1.5, estado: 'ok', aviso: false },
    { subpartida: '1208100000', producto: 'Harina', incoterm: 'FCA', lugar_id: 'puno', lugar: 'Puno', nuestro_precio: 420,
      punto_comparacion: 'FOB_FLETE', flete: null, comparable: null, mercado: 488, estado: 'falta_tarifa', aviso: false },
  ],
  exclusiones: [{ subpartida: '1208100000', motivo: 'otro_destino', declaraciones: 12, toneladas: 561, fob_prom: 408, importadores: 'R. TRADING S.A.' }],
  tendencia: [{ subpartida: '1208100000', ultima_semana: '2026-11-23', fob_ultima: 480, fob_anteriores: 490, cambio_pct: -2, sugerida: 'estable' }],
  lecturas: [{ subpartida: '1208100000', a: [{ incoterm: 'CPT', lugar: 'Desaguadero (Perú)', lista: 510, cif_competencia: 497, diferencia_pct: 2.6 }],
    b: { declaraciones_reynales: 3, toneladas_reynales: 261, fob_reynales: 483, fob_competencia: 488, fob_diferencia_pct: -1, cif_reynales: 493, cif_competencia: 497, cif_diferencia_pct: -0.8 } }],
  dudosos: { series: 0, items: 0 },
};

test('resumen versión 2: comparación por lugar, exclusiones, tendencia y lecturas', () => {
  const r = leerResumenMercado(crudoV2)!;
  assert.equal(r.version, 2);
  assert.equal(r.atipicoPct, 20);
  assert.match(r.desfase!, /2 a 6 semanas/);
  const fca = r.comparacion.find((c) => c.lugar_id === 'fab')!;
  assert.equal(fca.punto_comparacion, 'FOB_FLETE');
  assert.equal(fca.flete!.usd_t, 80.53);
  assert.equal(r.comparacion.find((c) => c.lugar_id === 'puno')!.estado, 'falta_tarifa');
  assert.equal(r.exclusiones[0].motivo, 'otro_destino');
  assert.equal(r.tendencia[0].sugerida, 'estable');
  assert.equal(r.lecturas[0].b!.cif_diferencia_pct, -0.8);
  assert.equal(r.ventana[0].propia_cif_t, 493);
});

test('versión 1: la comparación sin estado se deduce', () => {
  const c = leerResumenMercado(crudo)!.comparacion[0];
  assert.equal(c.estado, 'ok');
  assert.equal(c.comparable, 505, 'en la versión 1 se compara la lista directa');
});

test('marcas versión 2: el grupo manda; vigilar frente al FOB de la competencia', () => {
  const f = filasMarcas(leerResumenMercado(crudoV2)!, '1208100000');
  assert.equal(f.find((x) => x.marca === 'R TRADING')!.otroDestino, true);
  const xyz = f.find((x) => x.marca === 'XYZ')!;
  assert.equal(xyz.excluida, 'atipico');
  assert.equal(xyz.vigilar, false, 'un atípico no se vigila');
  assert.equal(f.find((x) => x.marca === 'SIN MARCA')!.vigilar, true, '440 frente al FOB 488');
  assert.equal(f.find((x) => x.marca === 'CAICO')!.vigilar, false);
});

test('tarjetas y sugerencias por lugar', () => {
  const r = leerResumenMercado(crudoV2)!;
  const [cpt, fca, puno] = [r.comparacion[0]!, r.comparacion[1]!, r.comparacion[2]!];
  assert.equal(tituloComparacion(cpt), 'CPT Desaguadero (Perú) frente al CIF');
  assert.equal(tituloComparacion(fca), 'FCA Planta Yacuiba + flete frente al FOB');
  assert.match(detalleComparacion(puno, 5), /Falta tarifa de flete de Puno/);
  assert.equal(detalleComparacion(cpt, 5), 'Dentro del margen del 5 %');
  assert.equal(comparacionDeSugerencia({ incoterm: 'FCA', lugar_id: 'fab', precio_minimo: 400, precio_maximo: 405, justificacion: '' }, r.comparacion), fca);
  assert.equal(comparacionDeSugerencia({ incoterm: 'FCA', lugar: 'puno', precio_minimo: 400, precio_maximo: 405, justificacion: '' }, r.comparacion), puno);
  assert.equal(comparacionDeSugerencia({ incoterm: 'CPT', precio_minimo: 500, precio_maximo: 505, justificacion: '' }, r.comparacion), cpt, 'versión 1: por Incoterm');
});

test('secciones por producto y costo del análisis (C0)', () => {
  const s: SeccionProductoMercado = {
    subpartida: '1202420000', producto: 'Maní', planta: 'Monteagudo', toneladas: 65.4, declaraciones: 4, fob_t: 1167, cif_t: 1214,
    toneladas_anterior: 10, fob_t_anterior: 1100, importadores: [], origenes: [],
    bolivia: { aparece: true, toneladas: 30, participacion_pct: 46.2, fob_t: 1233 }, punto_comparacion: null,
    comentario: '', comentario_bolivia: '', comentario_punto: '', oportunidad: '',
  };
  assert.equal(lineaSeccion(s), '65 t · FOB 1.167 · Bolivia 46 %');
  assert.equal(lineaSeccion({ ...s, bolivia: { aparece: false, toneladas: 0, participacion_pct: null, fob_t: null } }), '65 t · FOB 1.167 · sin Bolivia');
  assert.equal(lineaSeccion({ ...s, toneladas: 0 }), 'Sin importaciones en la ventana');
  assert.equal(textoCosto(0.18), 'US$ 0,18');
  assert.equal(textoCosto(0.0745), 'US$ 0,075');
  assert.equal(textoCosto(null), '');
  assert.equal(nombrePaisSunat('BO'), 'Bolivia');
  assert.equal(nombrePaisSunat('ZZ'), 'ZZ');
});
