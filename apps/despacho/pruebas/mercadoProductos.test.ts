// Precios → Mercado (C0 parte B): secciones por producto y costo del análisis de la IA.
import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { lineaBolivia, lineaSeccion, nombrePaisSunat, textoCosto, type SeccionProductoMercado } from '../src/lib/mercado.ts';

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
  assert.equal(textoCosto(null, false), 'incompleto (respondió un modelo sin precio conocido)', 'costo incompleto');
  assert.equal(textoCosto(0.18, true), 'US$ 0,18');
  assert.equal(lineaBolivia(s), '', 'análisis viejo sin Bolivia sin nuestras ventas');

  // Con nuestras propias ventas: el mercado y Bolivia se muestran sin ellas.
  const c: SeccionProductoMercado = {
    ...s, toneladas: 75, toneladas_nuestras: 10, fob_t: 1171, fob_t_sin_nuestras: 1167,
    bolivia: { aparece: true, toneladas: 40, participacion_pct: 53.3, fob_t: 1225, toneladas_nuestras: 10 },
    bolivia_sin_nuestras: { aparece: true, toneladas: 30, participacion_pct: 40, fob_t: 1233 },
  };
  assert.equal(lineaSeccion(c), '75 t (10 nuestras) · FOB sin nuestras 1.167 · Bolivia sin nuestras 40 %');
  assert.equal(lineaBolivia(c), 'Bolivia sin nuestras ventas: 30 t (40 %), FOB 1.233 USD/t · nuestras desde Bolivia: 10 t');
  const soloNuestras = { ...c, bolivia_sin_nuestras: { aparece: false, toneladas: 0, participacion_pct: null, fob_t: null } };
  assert.equal(lineaSeccion(soloNuestras), '75 t (10 nuestras) · FOB sin nuestras 1.167 · Bolivia: solo nuestras ventas');
  assert.equal(lineaBolivia(soloNuestras), 'Bolivia sin nuestras ventas: no aparece como origen · nuestras desde Bolivia: 10 t');
  assert.equal(nombrePaisSunat('BO'), 'Bolivia');
  assert.equal(nombrePaisSunat('ZZ'), 'ZZ');
});
