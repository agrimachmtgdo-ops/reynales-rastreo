import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { aFila, balanceCaptura, conceptosCierre, estadoEscrito, leerEscrito, pesoCierre, problemaCaptura, turnosPorVerificar, type Escrito } from '../src/lib/cierreCaptura.ts';

const e = (texto: string, x: Partial<Escrito> = {}): Escrito => ({ texto, sinRespaldo: false, nota: '', etapa_id: '', ...x });
const conceptos = conceptosCierre([
  { id: 'p', nombre: 'Grano partido', destino: 'his_ext', clasificacion: 'subproducto_extrusion', etapa_id: null, silo: { codigo: 'HIS-01' } },
  { id: 'r', nombre: 'Rechazo', destino: 'his_ext', clasificacion: 'subproducto_extrusion', etapa_id: null, silo: { codigo: 'HIS-01' } },
  { id: 'g', nombre: 'Granillo', destino: 'descarte', clasificacion: 'descarte_comercializable', etapa_id: null, silo: { codigo: 'DES-01' } },
  { id: 'm', nombre: 'Polvo', destino: 'descarte', clasificacion: 'merma_real', etapa_id: null, silo: null },
  { id: 'b', nombre: 'Barrido', destino: 'descarte', clasificacion: null, etapa_id: null, silo: { codigo: 'DES-01' } },
  { id: 's', nombre: 'Sacos rotos', destino: 'reproceso', clasificacion: 'reproceso', etapa_id: null, silo: null },
]);
const balance = (x: Record<string, string>, medido: number | null = null, exige = false) =>
  balanceCaptura(conceptos, new Map(Object.entries(x).map(([k, v]) => [k, estadoEscrito(e(v))])), 12000, medido, exige);

test('cierre: vacío no es cero', () => {
  assert.equal(pesoCierre('  '), null);
  assert.equal(pesoCierre('0'), 0);
  assert.equal(pesoCierre('0,0'), 0);
  assert.equal(estadoEscrito(e('')).estado, 'pendiente');
  assert.equal(estadoEscrito(e('0')).estado, 'cero');
  assert.equal(estadoEscrito(e('120,5')).estado, 'cantidad');
  assert.equal(estadoEscrito(e('', { sinRespaldo: true, nota: 'Falta la boleta' })).estado, 'sin_respaldo');
  assert.ok(estadoEscrito(e('', { sinRespaldo: true })).error);
});

test('cierre: separadores de miles y decimales', () => {
  for (const [t, v] of [['28.150', 28150], ['28 150', 28150], ['3.281,1', 3281.1], ['12.5', 12.5], ['12,5 kg', 12.5], ['1.045.650', 1045650], ['0450', 450]] as const) assert.equal(pesoCierre(t), v, t);
});

test('cierre: negativos, ambiguos y más de un decimal se rechazan', () => {
  for (const t of ['-5', '1e8', 'Infinity', '0,0001', '1,000', 'NaN', '10..00', '3,5.5', '5,25', 'abc']) assert.ok(Number.isNaN(pesoCierre(t)), t);
  assert.equal(estadoEscrito(e('-5')).error, 'No puede ser negativo.');
  assert.equal(estadoEscrito(e('-5')).estado, 'pendiente');
  assert.ok(estadoEscrito(e('250000')).error);
});

test('cierre: lo que falta se nombra y un dato sin respaldo no deja cerrar, pero sí guardar el avance', () => {
  const x: Record<string, Escrito> = { p: e('100'), r: e('0'), g: e(''), m: e('0'), b: e('0'), s: e('') };
  const de = (id: string) => x[id]!;
  assert.match(problemaCaptura(conceptos, de, true)!.mensaje, /^Faltan 2 cantidades por confirmar: Granillo, Sacos rotos\.$/);
  assert.equal(problemaCaptura(conceptos, de, true)!.campo, 'merma_g');
  assert.equal(problemaCaptura(conceptos, de, false), null);
  x.s = e('0'); x.g = e('', { sinRespaldo: true, nota: 'No hay boleta de la noche' });
  assert.match(problemaCaptura(conceptos, de, true)!.mensaje, /^Sin respaldo: Granillo\./);
  assert.equal(problemaCaptura(conceptos, de, false), null);
  x.p = e('-1');
  assert.equal(problemaCaptura(conceptos, de, false)!.campo, 'merma_p');
  x.p = e('100'); x.g = e('0');
  assert.equal(problemaCaptura(conceptos, de, true), null);
});

test('cierre: lo escrito viaja con su estado y el punto', () => {
  const f = new Map<string, string>([['merma_p', '1.200,5'], ['etapa_p', 'x1'], ['sin_g', 'on'], ['nota_g', ' Falta la boleta '], ['merma_r', '0']]);
  assert.deepEqual(aFila('p', leerEscrito(f, 'p')), { motivo_id: 'p', estado: 'cantidad', kg: 1200.5, etapa_id: 'x1', nota: null });
  assert.deepEqual(aFila('g', leerEscrito(f, 'g')), { motivo_id: 'g', estado: 'sin_respaldo', kg: null, etapa_id: null, nota: 'Falta la boleta' });
  assert.deepEqual(aFila('r', leerEscrito(f, 'r')), { motivo_id: 'r', estado: 'cero', kg: 0, etapa_id: null, nota: null });
  assert.equal(aFila('m', leerEscrito(f, 'm')).estado, 'pendiente');
});

test('cierre: sin todo confirmado no hay rendimiento (nunca un 100 % por falta de datos)', () => {
  const nada = balance({});
  assert.equal(nada.calculado, 12000);
  assert.equal(nada.comercial, null);
  assert.equal(nada.faltan, 6);
  const parcial = balance({ p: '1000', r: '500', g: '300', m: '0', b: '0' });
  assert.equal(parcial.comercial, null);
  assert.equal(parcial.grupos.subproducto_extrusion.kg, 1500);
  assert.equal(balance({ p: '0', r: '0', g: '0', m: '0', b: '0', s: '0' }).comercial, 100);
});

test('cierre: balance calculado; el reproceso no suma', () => {
  const b = balance({ p: '1.200,5', r: '800', g: '390', m: '10', b: '0', s: '40' });
  assert.equal(b.completo, true);
  assert.equal(b.calculado, 14400.5);
  assert.equal(b.grupos.reproceso.kg, 40);
  assert.deepEqual([b.comercial, b.aprovechamiento, b.descarte, b.merma], [83.3, 97.2, 2.7, 0.1]);
  assert.equal(b.medido, null);
  assert.equal(b.diferencia, null);
});

test('cierre: medido y diferencia con signo, sin volverla merma', () => {
  const x = { p: '1000', r: '0', g: '0', m: '0', b: '0', s: '0' };
  assert.equal(balance(x, 13100, true).diferencia, 100);
  assert.equal(balance(x, 12900, true).diferencia, -100);
  assert.equal(balance(x, 13100, true).merma, 0);
  assert.equal(balance(x, 13100, true).comercial, 91.6, 'con soya medida, los porcentajes son sobre lo medido');
  assert.equal(balance(x, null, true).completo, false, 'si se exige medir y falta, no hay rendimiento');
});

const h = (nombre: string, a: string, b: string) => ({ nombre, hora_inicio: `${a}:00`, hora_fin: `${b}:00` });
const tres = [h('Mañana - X', '03:00', '11:00'), h('Tarde - X', '11:00', '19:00'), h('Noche - X', '19:00', '03:00')];
const dos = [h('Mañana 12 h - X', '03:00', '15:00'), h('Tarde 12 h - X', '15:00', '03:00')];
test('cierre: turnos por verificar según las horas programadas, sin inventar turnos', () => {
  assert.deepEqual(turnosPorVerificar(tres, tres), []);
  assert.deepEqual(turnosPorVerificar(tres, [tres[0]!, tres[2]!]), [{ nombre: 'Tarde', desde: '11:00', hasta: '19:00' }]);
  assert.deepEqual(turnosPorVerificar(tres, [tres[1]!]), [{ nombre: 'Mañana', desde: '03:00', hasta: '11:00' }, { nombre: 'Noche', desde: '19:00', hasta: '03:00' }]);
  assert.deepEqual(turnosPorVerificar(tres, dos), [], 'el día se trabajó en 2 turnos de 12 h aunque hoy estén activos los de 8 h');
  assert.deepEqual(turnosPorVerificar(dos, [tres[0]!, tres[2]!], [...dos, ...tres]), [{ nombre: 'Tarde', desde: '11:00', hasta: '19:00' }], 'y al revés');
  assert.deepEqual(turnosPorVerificar(tres.slice(0, 2), tres.slice(0, 2)), [], 'línea que no trabaja de noche');
  assert.deepEqual(turnosPorVerificar(tres, [{ nombre: 'x', hora_inicio: null, hora_fin: null }]), [], 'sin horario no hay con qué comparar');
  assert.deepEqual(turnosPorVerificar([], [tres[0]!]), []);
});

test('cierre: el servidor toma los conceptos del catálogo y Monteagudo conserva su formulario', () => {
  const acciones = readFileSync(new URL('../src/app/planta/acciones.ts', import.meta.url), 'utf8');
  const leer = acciones.slice(acciones.indexOf('async function leerCaptura'), acciones.indexOf('async function datosCierre'));
  assert.match(leer, /from\('motivos_planta'\)/);
  assert.match(leer, /problemaCaptura\(conceptos/);
  const pagina = readFileSync(new URL('../src/app/(panel)/produccion/turnos/cierre/page.tsx', import.meta.url), 'utf8');
  assert.match(pagina, /yac && !cierre \? \(/);
  assert.match(pagina, /accion=\{registrarCierreDia\.bind/);
});
