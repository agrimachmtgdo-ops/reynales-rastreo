import { test } from 'node:test';
import assert from 'node:assert/strict';
import { claseSugerida, clasesQueCumple, composicionDe, evaluarComposicion, fueraDeCalibre, nombreCorto } from '../src/lib/composicion.ts';

const c = (c1: number, c2: number, c3: number) => ({ c1, c2, c3 });

test('reglas de la ficha (iguales a public.clases_tamano)', () => {
  assert.deepEqual(clasesQueCumple(c(85, 10, 0)), ['C-1', 'C-1:C-2']);
  assert.deepEqual(clasesQueCumple(c(58, 27, 9)), ['C-1:C-2']);
  assert.deepEqual(clasesQueCumple(c(30, 45, 15)), ['C-2:C-1']);
  assert.deepEqual(clasesQueCumple(c(20, 55, 25)), ['C-2:C-1', 'C-2:C-3']);
  assert.deepEqual(clasesQueCumple(c(5, 50, 35)), []);
  assert.deepEqual(clasesQueCumple(c(35, 35, 20)), ['C-1:C-2']);
  assert.deepEqual(clasesQueCumple(c(80, 10, 5)), ['C-1:C-2'], '80 % justo no es C-1 (pide más de 80)');
});

test('sugerida: la pura primero; si no, la registrada si cumple; si no, la primera mezcla', () => {
  assert.equal(claseSugerida(c(85, 10, 0), 'C-1:C-2'), 'C-1');
  assert.equal(claseSugerida(c(20, 55, 25), 'C-2:C-3'), 'C-2:C-3');
  assert.equal(claseSugerida(c(20, 55, 25), 'C-1'), 'C-2:C-1');
  assert.equal(claseSugerida(c(5, 50, 35), 'C-2'), null);
});

test('evaluar contra la clase registrada', () => {
  assert.deepEqual(evaluarComposicion(c(58, 27, 9), 'C-1'), { clases: ['C-1:C-2'], sugerida: 'C-1:C-2', cumple: false });
  assert.equal(evaluarComposicion(c(58, 27, 9), 'C-1:C-2').cumple, true);
  assert.equal(evaluarComposicion(c(58, 27, 9), null).cumple, null);
  assert.equal(fueraDeCalibre(c(58, 27, 9)), 6);
  assert.equal(fueraDeCalibre(c(60, 40, 0)), 0);
});

test('composición del último control en planta con los 3 valores', () => {
  const params = [
    { id: 'a', nombre: 'Grano C-1', clase_tamano: 'C-1' as const },
    { id: 'b', nombre: 'Grano C-2', clase_tamano: 'C-2' as const },
    { id: 'd', nombre: 'Grano C-3', clase_tamano: 'C-3' as const },
    { id: 'h', nombre: 'Humedad', clase_tamano: null },
  ];
  const analisis = [
    { tipo: 'planta', valores: { a: 50, b: 30, d: 10 }, creado_en: '2026-12-01T10:00:00Z' },
    { tipo: 'planta', valores: { a: 58, b: 27, d: 9 }, creado_en: '2026-12-02T10:00:00Z' },
    { tipo: 'planta', valores: { h: 11 }, creado_en: '2026-12-03T10:00:00Z' },
    { tipo: 'laboratorio', valores: { a: 1, b: 1, d: 1 }, creado_en: '2026-12-04T10:00:00Z' },
  ];
  assert.deepEqual(composicionDe(params, analisis), { c1: 58, c2: 27, c3: 9, creado_en: '2026-12-02T10:00:00Z' });
  assert.equal(composicionDe(params.slice(0, 2), analisis), null, 'sin los 3 parámetros no hay composición');
  assert.equal(composicionDe(params, []), null);
});

test('nombre corto de la clase', () => {
  assert.equal(nombreCorto('Soya en grano C-1:C-2', 'Soya en grano'), 'C-1:C-2');
  assert.equal(nombreCorto('Harina', null), 'Harina');
});

test('composición para el COA (solo parámetros activos)', async () => {
  const { composicionCoa } = await import('../src/lib/composicion.ts');
  const { armarCoa } = await import('../src/lib/coa.ts');
  const params = [
    { id: 'a', producto_id: 's', momento: 'planta' as const, nombre: 'Grano C-1', unidad: '%', tipo: 'numero' as const, minimo: 0, maximo: 100, aceptado: null, referencia: null, obligatorio: true, retiene: false, orden: 130, activo: true, clase_tamano: 'C-1' as const },
    { id: 'b', producto_id: 's', momento: 'planta' as const, nombre: 'Grano C-2', unidad: '%', tipo: 'numero' as const, minimo: 0, maximo: 100, aceptado: null, referencia: null, obligatorio: true, retiene: false, orden: 131, activo: true, clase_tamano: 'C-2' as const },
    { id: 'd', producto_id: 's', momento: 'planta' as const, nombre: 'Grano C-3', unidad: '%', tipo: 'numero' as const, minimo: 0, maximo: 100, aceptado: null, referencia: null, obligatorio: true, retiene: false, orden: 132, activo: true, clase_tamano: 'C-3' as const },
  ];
  const analisis = [{ tipo: 'planta' as const, etapa: null, laboratorio: null, numero_informe: null, fecha_muestra: null, valores: { a: 58, b: 27, d: 9 }, creado_en: '2026-12-02T10:00:00Z' }];
  const comp = composicionCoa(params, analisis, 'C-1');
  assert.deepEqual(comp, { c1: 58, c2: 27, c3: 9, fuera: 6, clases: ['C-1:C-2'], clase: 'C-1', cumple: false });
  assert.equal(composicionCoa(params.map((p) => ({ ...p, activo: false })), analisis, 'C-1'), null);

  const borrador = armarCoa({ parametros: params, analisis, muestreoEtapas: false, liberado: false, motivoLiberacion: null, composicion: comp });
  assert.equal(borrador.conforme, false, 'sin liberar, la composición que no corresponde no es conforme');
  assert.equal(borrador.planta?.filas.length ?? 0, 0, 'los % de composición no se repiten en la tabla de planta');
  const liberado = armarCoa({ parametros: params, analisis, muestreoEtapas: false, liberado: true, motivoLiberacion: 'Cliente acepta', composicion: comp });
  assert.match(liberado.observaciones[0] ?? '', /cumple C-1:C-2; liberado como C-1 \(«Cliente acepta»\)/);
});
