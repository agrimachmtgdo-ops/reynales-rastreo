import { test } from 'node:test';
import assert from 'node:assert/strict';
import { armarCoa, especificacionParametro, type AnalisisCoa } from '../src/lib/coa.ts';
import type { Parametro } from '../src/lib/calidad.ts';

const p = (x: Partial<Parametro> & Pick<Parametro, 'id' | 'nombre' | 'momento'>): Parametro => ({
  producto_id: 's', unidad: '%', tipo: 'numero', minimo: null, maximo: null, aceptado: null, referencia: null,
  obligatorio: true, retiene: true, orden: 0, activo: true, ...x,
});
const PARAMS = [
  p({ id: 'hum', nombre: 'Humedad', momento: 'planta', minimo: 9, maximo: 13, orden: 10 }),
  p({ id: 'ins', nombre: 'Insectos vivos', momento: 'planta', tipo: 'si_no', aceptado: false, unidad: null, orden: 20 }),
  p({ id: 'pro', nombre: 'Proteína', momento: 'laboratorio', minimo: 36, orden: 10 }),
  p({ id: 'gra', nombre: 'Grasa', momento: 'laboratorio', minimo: 16, retiene: false, orden: 20 }),
  p({ id: 'b1', nombre: 'Aflatoxina B1', momento: 'laboratorio', maximo: 8, unidad: 'ppb', orden: 40 }),
  p({ id: 'vie', nombre: 'Viejo', momento: 'planta', activo: false }),
];
const a = (x: Partial<AnalisisCoa> & Pick<AnalisisCoa, 'tipo' | 'valores' | 'creado_en'>): AnalisisCoa => ({
  etapa: null, laboratorio: null, numero_informe: null, fecha_muestra: null, ...x,
});

test('especificación sin unidad', () => {
  assert.equal(especificacionParametro(PARAMS[0]!), '9 – 13');
  assert.equal(especificacionParametro(PARAMS[1]!), 'No');
  assert.equal(especificacionParametro(PARAMS[2]!), 'mín. 36');
});

test('COA de soya liberada con grasa aceptada y 3 muestras', () => {
  const coa = armarCoa({
    parametros: PARAMS, muestreoEtapas: true, liberado: true, motivoLiberacion: 'Cliente acepta grasa',
    analisis: [
      a({ tipo: 'planta', valores: { hum: 14 }, creado_en: '2026-12-02T10:00:00Z' }),
      a({ tipo: 'planta', valores: { hum: 11.8, ins: false }, creado_en: '2026-12-02T12:00:00Z', fecha_muestra: '2026-12-02' }),
      a({ tipo: 'laboratorio', etapa: 'inicio', valores: { b1: 9 }, creado_en: '2026-12-03T08:00:00Z', laboratorio: 'SGS', numero_informe: '1' }),
      a({ tipo: 'laboratorio', etapa: 'inicio', valores: { b1: 2.1 }, creado_en: '2026-12-03T09:00:00Z' }),
      a({ tipo: 'laboratorio', etapa: 'medio', valores: { b1: 2.8 }, creado_en: '2026-12-03T10:00:00Z' }),
      a({ tipo: 'laboratorio', etapa: 'final', valores: { b1: 3, pro: 37.2, gra: 15.6 }, creado_en: '2026-12-03T11:00:00Z', laboratorio: 'SGS', numero_informe: 'LAB-4471' }),
    ],
  });
  assert.deepEqual(coa.planta?.filas.map((f) => [f.parametro, f.resultado, f.dictamen]), [['Humedad', '11,8', 'conforme'], ['Insectos vivos', 'No', 'conforme']]);
  assert.equal(coa.planta?.fecha, '2026-12-02');
  assert.deepEqual(coa.laboratorio?.filas.map((f) => [f.parametro, f.dictamen, f.nota]), [['Proteína', 'conforme', null], ['Grasa', 'aceptado', 1]]);
  assert.equal(coa.laboratorio?.fuente, 'SGS · informe LAB-4471');
  assert.deepEqual(coa.aflatoxinas?.filas[0]?.valores, { inicio: '2,1', medio: '2,8', final: '3' });
  assert.equal(coa.aflatoxinas?.filas[0]?.dictamen, 'conforme');
  assert.equal(coa.aflatoxinas?.completas, true);
  assert.equal(coa.observaciones.length, 1);
  assert.match(coa.observaciones[0]!, /^Grasa 15,6 % \(mín\. 16 %\).*«Cliente acepta grasa»/);
  assert.equal(coa.conforme, true);
});

test('borrador: falta una muestra, valor de evaluación fuera y sin liberar', () => {
  const coa = armarCoa({
    parametros: PARAMS, muestreoEtapas: true, liberado: false, motivoLiberacion: null,
    analisis: [a({ tipo: 'laboratorio', etapa: 'inicio', valores: { b1: 2, gra: 15 }, creado_en: '2026-12-03T09:00:00Z' })],
  });
  assert.equal(coa.planta, null);
  assert.equal(coa.aflatoxinas?.completas, false);
  assert.equal(coa.aflatoxinas?.filas[0]?.dictamen, 'sin_dato');
  assert.equal(coa.laboratorio?.filas.find((f) => f.parametro === 'Grasa')?.dictamen, 'fuera');
  assert.equal(coa.conforme, false);
});

test('sin 3 muestras (harina): las aflatoxinas van en la tabla del laboratorio', () => {
  const coa = armarCoa({
    parametros: PARAMS, muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [a({ tipo: 'laboratorio', valores: { b1: 12, pro: 40 }, creado_en: '2026-12-03T09:00:00Z' })],
  });
  assert.equal(coa.aflatoxinas, null);
  assert.equal(coa.laboratorio?.filas.find((f) => f.parametro === 'Aflatoxina B1')?.dictamen, 'rechazo');
  assert.equal(coa.laboratorio?.filas.find((f) => f.parametro === 'Grasa')?.dictamen, 'sin_dato');
  assert.equal(coa.conforme, false);
});

test('un informe vacío no respalda nada: soya sin laboratorio exigido no muestra tabla vacía', () => {
  const soya = [PARAMS[0]!, { ...PARAMS[2]!, obligatorio: false }];
  const coa = armarCoa({
    parametros: soya, muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [a({ tipo: 'planta', valores: { hum: 11 }, creado_en: '2026-12-02T12:00:00Z' }), a({ tipo: 'laboratorio', valores: {}, creado_en: '2026-12-03T09:00:00Z' })],
  });
  assert.equal(coa.laboratorio, null);
  assert.equal(coa.externoNoExigido, true);
  assert.equal(coa.conforme, true);
});

test('sin ningún resultado no hay conformidad', () => {
  const coa = armarCoa({ parametros: [{ ...PARAMS[2]!, obligatorio: false }], muestreoEtapas: false, liberado: true, motivoLiberacion: null, analisis: [a({ tipo: 'laboratorio', valores: {}, creado_en: '2026-12-03T09:00:00Z' })] });
  assert.equal(coa.conforme, false);
});

test('obligatorio sin límite aprobado o sin resultado: revisión pendiente, no conforme', () => {
  const coa = armarCoa({
    parametros: [PARAMS[0]!, { ...PARAMS[2]!, minimo: null }, PARAMS[3]!], muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [a({ tipo: 'planta', valores: { hum: 11 }, creado_en: '2026-12-02T12:00:00Z' }), a({ tipo: 'laboratorio', valores: { pro: 35 }, creado_en: '2026-12-03T09:00:00Z' })],
  });
  assert.equal(coa.conforme, false);
  assert.deepEqual(coa.pendientes, ['Proteína: sin límite aprobado', 'Grasa: sin resultado']);
});

test('una versión corregida y un avance parcial no entran al certificado', () => {
  const coa = armarCoa({
    parametros: [PARAMS[0]!], muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [
      a({ id: '1', tipo: 'planta', valores: { hum: 20 }, creado_en: '2026-12-02T12:00:00Z' }),
      a({ id: '2', corrige_id: '1', tipo: 'planta', valores: { hum: 11 }, creado_en: '2026-12-02T13:00:00Z' }),
      a({ id: '3', parcial: true, tipo: 'planta', valores: { hum: 12 }, creado_en: '2026-12-02T14:00:00Z' }),
    ],
  });
  assert.equal(coa.planta?.filas[0]?.resultado, '11');
  assert.equal(coa.conforme, true);
});

test('la humedad que un lote anterior trae solo en el informe del laboratorio sigue bajo ese informe', () => {
  const parametros = [p({ id: 'hum', nombre: 'Humedad', momento: 'planta', minimo: 5, maximo: 9 }), p({ id: 'olor', nombre: 'Olor ajeno', momento: 'planta', tipo: 'si_no', aceptado: false, unidad: null })];
  const informe = a({ tipo: 'laboratorio', valores: { hum: 7 }, creado_en: '2026-12-03T09:00:00Z' });
  const antes = armarCoa({ parametros, muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [a({ tipo: 'planta', valores: { olor: false }, creado_en: '2026-12-02T12:00:00Z' }), informe] });
  assert.deepEqual(antes.planta!.filas.map((f) => f.parametro), ['Olor ajeno']);
  assert.deepEqual(antes.laboratorio!.filas.map((f) => [f.parametro, f.resultado]), [['Humedad', '7']]);
  assert.equal(antes.conforme, true);
  // Medida en planta: va con el control de planta y no se repite.
  const ahora = armarCoa({ parametros, muestreoEtapas: false, liberado: true, motivoLiberacion: null,
    analisis: [a({ tipo: 'planta', valores: { olor: false, hum: 8 }, creado_en: '2026-12-02T12:00:00Z' }), informe] });
  assert.equal(ahora.planta!.filas.find((f) => f.parametro === 'Humedad')!.resultado, '8');
  assert.equal(ahora.laboratorio, null);
});
