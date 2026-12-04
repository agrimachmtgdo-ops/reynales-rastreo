// Pruebas del análisis: node --experimental-strip-types supabase/functions/mercado-analisis/analisis.test.ts
import { strict as assert } from 'node:assert';
import { ESQUEMA, mensajeUsuario, MODELO, revisarAnalisis, SISTEMA } from './analisis.ts';

const bueno = {
  resumen: 'El FOB de la harina bajó de 491 a 486 USD por tonelada en la última semana, con volumen estable.',
  tendencia: 'baja',
  tendencia_detalle: 'Noviembre unos 25 USD por debajo de octubre.',
  competidores: [{ marca: 'CAICO', incoterm: 'FCA', lugar: 'SANTA CRUZ', precio_t: 498, comentario: 'Precio en Santa Cruz.' }],
  sugerencias: [
    { incoterm: 'CPT', precio_minimo: 495.4, precio_maximo: 505.6, justificacion: 'Cerca del CIF de mercado.' },
    { incoterm: 'FOB', precio_minimo: 480, precio_maximo: 495, justificacion: 'FOB de mercado 486.' },
  ],
  riesgos: ['Pocas declaraciones en la última semana', '  '],
  confianza: 'media',
};

const a = revisarAnalisis(structuredClone(bueno));
assert.equal(a.sugerencias[0].precio_minimo, 495, 'redondea los precios');
assert.equal(a.sugerencias[0].precio_maximo, 506);
assert.deepEqual(a.riesgos, ['Pocas declaraciones en la última semana'], 'quita riesgos vacíos');

const mal = (cambio: Record<string, unknown>, motivo: RegExp, msg: string) =>
  assert.throws(() => revisarAnalisis({ ...structuredClone(bueno), ...cambio }), motivo, msg);
mal({ resumen: 'corto' }, /resumen/, 'resumen vacío');
mal({ tendencia: 'arriba' }, /Tendencia/, 'tendencia fuera de la lista');
mal({ confianza: 'total' }, /Confianza/, 'confianza fuera de la lista');
mal({ sugerencias: [{ incoterm: 'EXW', precio_minimo: 400, precio_maximo: 410, justificacion: 'x' }] }, /Incoterm/, 'Incoterm no permitido');
mal({ sugerencias: [{ incoterm: 'CPT', precio_minimo: 520, precio_maximo: 500, justificacion: 'x' }] }, /Rango/, 'mínimo mayor que máximo');
mal({ sugerencias: [{ incoterm: 'CPT', precio_minimo: 5, precio_maximo: 9, justificacion: 'x' }] }, /Rango/, 'precio por kilo en vez de tonelada');
mal({ sugerencias: [bueno.sugerencias[0], bueno.sugerencias[0]] }, /dos veces/, 'Incoterm repetido');
mal({ competidores: null }, /listas/, 'faltan listas');
assert.throws(() => revisarAnalisis(null), /objeto/);

// El esquema exige todos los campos y no admite campos extra (requisito de las salidas estructuradas).
assert.equal(ESQUEMA.additionalProperties, false);
assert.deepEqual([...ESQUEMA.required].sort(), Object.keys(ESQUEMA.properties).sort());
assert.equal(ESQUEMA.properties.sugerencias.items.additionalProperties, false);

const m = mensajeUsuario({ hasta: '2026-11-28', ventana_desde: '2026-11-02', semanas: [{ fob_t: 486 }] });
assert.match(m, /hasta el 2026-11-28/);
assert.match(m, /"fob_t":486/);
assert.match(SISTEMA, /No inventes cifras/);
assert.match(SISTEMA, /una persona decide/);
assert.equal(MODELO, 'claude-opus-5-5');

console.log('✔ análisis de mercado: todas las pruebas pasaron');
