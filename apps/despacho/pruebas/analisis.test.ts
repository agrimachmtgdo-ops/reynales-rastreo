import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  aIso, cambiosFicha, claseDe, conclusion, estadoMuestra, faltanCriterios, faltaEn, horaToma, kilos, leer, listoParaDictaminar, loQueFalta, momento, puntoDe, revisarPesos, simular,
  type LimiteMuestra, type MuestraLab, type ParametroFicha,
} from '../src/lib/analisis.ts';

const par = (x: Partial<ParametroFicha>): ParametroFicha => ({ clave: 'h', etapa: 'planta', nombre: 'Humedad', unidad: '%', tipo: 'numero', minimo: null, maximo: null, aceptado: null, exigencia: 'obligatorio', accion: 'retener', frecuencia: 'Por lote', intervalo: null, en_certificado: true, metodo: null, base: 'Sin especificar', muestra: null, decimales: null, fuente: null, clase_tamano: null, ...x });
const lim = (x: Partial<LimiteMuestra>): LimiteMuestra => ({ id: 'a', nombre: 'A', unidad: '%', minimo: null, maximo: 10, aceptado: null, obligatorio: true, ...x });

test('un dato ausente no se convierte en cero', () => {
  assert.equal(leer(''), null); assert.equal(leer('0'), 0); assert.equal(leer('12,5'), 12.5); assert.ok(Number.isNaN(leer('doce')));
  assert.equal(kilos(null), 'Sin dato'); assert.equal(kilos(0), '0 kg'); assert.equal(kilos(20000), '20.000 kg');
});

test('las horas son de Bolivia', () => {
  assert.equal(aIso('2026-12-31T08:15'), '2026-12-31T08:15:00-04:00');
  assert.match(momento('2027-01-01T02:30:00Z'), /^31\/12\/2026 · 22:30/);
  const ahora = Date.parse('2026-12-31T12:00:00Z');
  assert.deepEqual(['', '2026-12-31T09:00', '2026-12-31T07:00', '2026-12-31T07:50'].map((x) => horaToma(x, ahora, 30)), ['falta', 'futura', 'tardia', 'ok']);
});

test('composición por pesos: se controla la suma y se piden todos', () => {
  const k = ['c1', 'c2'];
  assert.equal(revisarPesos({ total: '100', c1: '60', c2: '40' }, k, true).error, null);
  assert.match(revisarPesos({ total: '100', c1: '60', c2: '41' }, k, true).error!, /suman 101 g/);
  assert.match(revisarPesos({ total: '100', c1: '60', c2: '39' }, k, true).error!, /Faltan 1 g/);
  assert.match(revisarPesos({ total: '100', c1: '60', c2: '' }, k, true).error!, /Complete todos/);
  assert.equal(revisarPesos({ total: '250', c1: '50', c2: '' }, k, false).pct.c1, 20);
  assert.equal(revisarPesos({ total: '250', c1: '50', c2: '' }, k, false).pct.c2, undefined);
});

test('clase de soya y revisión cuando dos clases coinciden', () => {
  assert.equal(claseDe(85, 10, 5), 'C-1'); assert.equal(claseDe(5, 10, 85), 'C-3'); assert.equal(claseDe(50, 30, 20), 'C-1:C-2');
  assert.equal(claseDe(20, 70, 10), 'Revisión por coincidencia'); assert.equal(claseDe(20, 20, 60), 'Sin clase');
});

test('cada requisito de la base cae en un punto de la revisión', () => {
  assert.equal(puntoDe('Ninguna prueba «Crudo» sin resolver'), 'proceso'); assert.equal(puntoDe('Informe del laboratorio'), 'documento');
  assert.equal(puntoDe('La muestra cubre la producción vigente del lote'), 'cobertura'); assert.equal(puntoDe('Cualquier requisito nuevo'), 'producto');
  assert.equal(loQueFalta('La muestra cubre la producción vigente del lote'), 'Falta una muestra que cubra la producción vigente'); assert.equal(loQueFalta('Control de planta completo: falta Humedad'), 'Falta en el control de planta: Humedad'); assert.equal(loQueFalta('Requisito nuevo'), 'Requisito nuevo');
  const r = [{ requisito: 'Informe del laboratorio', cumple: false, exige_motivo: false }, { requisito: 'Otro', cumple: true, exige_motivo: false }];
  assert.equal(faltaEn(r, 'documento').length, 1); assert.equal(listoParaDictaminar(r), false); assert.equal(listoParaDictaminar([]), false, 'sin evidencia no hay dictamen');
});

test('sin límite aprobado o sin resultado no hay conformidad', () => {
  assert.equal(conclusion([lim({})], { a: 9 }), 'Conforme'); assert.equal(conclusion([lim({})], { a: 11 }), 'Fuera de límite');
  assert.equal(conclusion([lim({}), lim({ id: 'b' })], { a: 9 }), 'Incompleto'); assert.equal(conclusion([lim({ maximo: null })], { a: 9 }), 'Sin límite aprobado'); assert.equal(conclusion([lim({})], {}), 'Documental');
});

test('estado de la muestra: plazo, resultado y alcance', () => {
  const m = { informe: null, envio: null, vigente: true, cubre_lote: true, fraccion_id: null } as unknown as MuestraLab;
  assert.equal(estadoMuestra(m, '2026-12-31'), 'Por enviar');
  const e = { ...m, envio: { laboratorio: 'L', enviado_en: '2026-12-20', entrega_prevista: '2026-12-30', usuario: null } };
  assert.equal(estadoMuestra(e, '2026-12-31'), 'Vencida'); assert.equal(estadoMuestra(e, '2026-12-30'), 'En laboratorio');
  const i = { ...e, informe: { limites: [lim({})], valores: { a: 9 } } as unknown as MuestraLab['informe'] };
  assert.equal(estadoMuestra(i, '2026-12-31'), 'Conforme'); assert.equal(estadoMuestra({ ...i, vigente: false }, '2026-12-31'), 'Revisar alcance'); assert.equal(estadoMuestra({ ...i, cubre_lote: false }, '2026-12-31'), 'Revisar alcance');
});

test('fichas: criterio pendiente, simulación y cambios entre versiones', () => {
  assert.equal(faltanCriterios({ parametros: [par({}), par({ clave: 'p', maximo: 5 }), par({ clave: 'q', exigencia: 'opcional' })], condiciones: [] }).length, 1);
  assert.equal(simular(par({}), 8), 'Falta límite'); assert.equal(simular(par({ maximo: 9 }), null), 'Falta resultado'); assert.equal(simular(par({ maximo: 9 }), 9.1), 'Retener'); assert.equal(simular(par({ maximo: 9 }), 9), 'Conforme'); assert.equal(simular(par({ maximo: 9, accion: 'evaluar' }), 10), 'Evaluar');
  const c = cambiosFicha({ parametros: [par({ maximo: 8 })], condiciones: [] }, { parametros: [par({ maximo: 9 }), par({ clave: 'z' })], condiciones: [] });
  assert.deepEqual(c.map((x) => [x.p.clave, x.retirado, x.antes?.maximo]), [['h', false, 9], ['z', true, null]]);
});
