import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { alertasCierre, balanceCaptura, conceptosCierre, faltaCierre, filasCierre, filasRegistradas, netoPesaje, pesoCierre, porcentajeDe, turnosPorVerificar, type Declaracion, type Pesaje } from '../src/lib/cierreCaptura.ts';

const conceptos = conceptosCierre([
  { id: 'p', nombre: 'Grano partido', destino: 'his_ext', clasificacion: 'subproducto_extrusion', etapa_id: null, silo: { codigo: 'HIS-01' } },
  { id: 'r', nombre: 'Rechazo', destino: 'his_ext', clasificacion: 'subproducto_extrusion', etapa_id: 'optica', silo: { codigo: 'HIS-01' } },
  { id: 'g', nombre: 'Granillo', destino: 'descarte', clasificacion: 'descarte_comercializable', etapa_id: null, silo: { codigo: 'DES-01' } },
  { id: 'm', nombre: 'Polvo', destino: 'descarte', clasificacion: 'merma_real', etapa_id: null, silo: null },
  { id: 'b', nombre: 'Barrido', destino: 'descarte', clasificacion: null, etapa_id: null, silo: { codigo: 'DES-01' } },
  { id: 's', nombre: 'Sacos rotos', destino: 'reproceso', clasificacion: 'reproceso', etapa_id: null, silo: null },
]);
let sig = 0;
const pesaje = (motivo_id: string, neto: number, recipiente: string | null = null): Pesaje => ({ id: `x${++sig}`, motivo_id, bruto: null, tara: null, neto, recipiente, pesado_en: '2026-01-02T08:00:00Z', pesado_por: 'w', responsable: 'W', version: 1 });
const dec = (motivo_id: string, estado: Declaracion['estado'], x: Partial<Declaracion> = {}): Declaracion => ({ motivo_id, estado, nota: null, etapa_id: null, ...x });
const filas = (pesajes: Pesaje[], ...conceptosDia: Declaracion[]) => filasCierre(conceptos, { pesajes, conceptos: conceptosDia, historial: [] });
const cero = (...ids: string[]) => ids.map((i) => dec(i, 'cero'));
const e = (bruto: string, tara: string, neto = '') => netoPesaje({ bruto, tara, neto });

test('cierre: sin pesajes es pendiente, nunca cero', () => {
  const f = filas([pesaje('p', 800.5), pesaje('p', 400)], dec('g', 'cero'), dec('b', 'sin_respaldo', { nota: 'Falta la boleta' }), dec('m', null, { etapa_id: 'e1' }));
  assert.deepEqual(f.map((x) => [x.id, x.estado, x.kg]), [['p', 'cantidad', 1200.5], ['r', 'pendiente', null], ['g', 'cero', 0], ['m', 'pendiente', null], ['b', 'sin_respaldo', null], ['s', 'pendiente', null]]);
  assert.equal(f.find((x) => x.id === 'r')!.etapa, 'optica', 'punto único configurado: queda elegido');
  assert.equal(f.find((x) => x.id === 'g')!.etapa, null, 'sin configurar no se inventa');
  assert.equal(f.find((x) => x.id === 'm')!.etapa, 'e1');
});

test('cierre: un pesaje cuyo concepto salió del catálogo no desaparece', () => {
  const f = filas([{ ...pesaje('zz', 50), motivo: 'Viejo' }]);
  assert.deepEqual(f.filter((x) => x.id === 'zz').map((x) => [x.nombre, x.kg, x.estado]), [['Viejo (fuera del catálogo)', 50, 'cantidad']]);
});

test('cierre: neto = bruto menos tara, o neto directo', () => {
  assert.equal(e('812,5', '12').neto, 800.5);
  assert.equal(e('1.045', '0').neto, 1045);
  assert.equal(e('', '', '300').neto, 300);
  assert.equal(e('', '', '300').bruto, null, 'el neto directo no inventa bruto');
  for (const [b, t, n, campo] of [['812', '', '', 'tara'], ['', '12', '', 'bruto'], ['10', '10', '', 'tara'], ['10', '12', '', 'tara'], ['-10', '2', '', 'bruto'], ['10', '-2', '', 'tara'], ['', '', '-5', 'neto'], ['', '', '0', 'neto'], ['', '', '', 'neto'], ['', '', '5,25', 'neto'], ['', '', '250.000', 'neto']] as const) {
    assert.equal(e(b, t, n).problema?.campo, campo, `${b}|${t}|${n}`);
    assert.equal(e(b, t, n).neto, null);
  }
  assert.equal(e('', '', '-5').problema!.mensaje, 'No puede ser negativo.');
  assert.equal(e('812', '').incompleto, true, 'a medio escribir todavía no es un error');
});

test('cierre: separadores de miles y decimales', () => {
  for (const [t, v] of [['35.200', 35200], ['35 200', 35200], ['3.281,1', 3281.1], ['12.5', 12.5], ['12,5 kg', 12.5], ['1.045.650', 1045650], ['0450', 450]] as const) assert.equal(pesoCierre(t), v, t);
});

test('cierre: negativos, ambiguos y más de un decimal se rechazan', () => {
  assert.equal(pesoCierre('  '), null);
  assert.equal(pesoCierre('0,0'), 0);
  for (const t of ['-5', '1e8', 'Infinity', '0,0001', '1,000', 'NaN', '10..00', '3,5.5', '5,25', 'abc']) assert.ok(Number.isNaN(pesoCierre(t)), t);
});

test('cierre: lo que falta se nombra y un dato sin respaldo no deja cerrar', () => {
  assert.deepEqual(faltaCierre(filas([pesaje('p', 100)], ...cero('r', 'm', 'b')))!, { id: 'g', mensaje: 'Falta registrar: Granillo, Sacos rotos. Agregue los pesajes, o confirme el cero si comprobó que no hubo.' });
  assert.match(faltaCierre(filas([pesaje('g', 50)], dec('g', 'sin_respaldo', { nota: 'Falta la noche' }), ...cero('p', 'r', 'm', 'b', 's')))!.mensaje, /^Sin respaldo: Granillo\./);
  assert.equal(faltaCierre(filas([pesaje('p', 100)], ...cero('r', 'g', 'm', 'b', 's'))), null);
});

test('cierre: con datos pendientes todo es provisional y nunca hay un 100 % por falta de datos', () => {
  const nada = balanceCaptura(filas([]), 12000, null);
  assert.equal(nada.certeza, 'provisional');
  assert.ok(nada.indicadores.every((x) => x.pct == null));
  assert.equal(nada.faltan, 6);
  const parcial = balanceCaptura(filas([pesaje('p', 1000)], dec('r', 'cero')), 12000, null);
  assert.deepEqual([parcial.certeza, parcial.calculado, porcentajeDe(parcial, 1000)], ['provisional', 13000, 7.7]);
  const i = Object.fromEntries(parcial.indicadores.map((x) => [x.id, x.pct]));
  assert.deepEqual([i.seleccionada, i.aprovechamiento, i.merma, i.g], [92.3, null, null, null]);
});

test('cierre: indicadores por concepto y por destino; el reproceso no suma y nada de esto es merma', () => {
  const b = balanceCaptura(filas([pesaje('p', 800.5), pesaje('p', 400), pesaje('r', 800), pesaje('g', 390), pesaje('m', 10), pesaje('s', 40)], dec('b', 'cero')), 12000, null);
  assert.deepEqual([b.completo, b.certeza, b.calculado, b.medido, b.diferencia], [true, 'estimado', 14400.5, null, null]);
  assert.deepEqual([b.grupos.subproducto_extrusion.kg, b.grupos.descarte_comercializable.kg, b.grupos.reproceso.kg], [2000.5, 390, 40]);
  assert.deepEqual(b.indicadores.map((x) => [x.id, x.kg, x.pct]), [['seleccionada', 12000, 83.3], ['p', 1200.5, 8.3], ['r', 800, 5.6], ['g', 390, 2.7], ['extrusion', 2000.5, 13.9], ['comercial', 390, 2.7], ['aprovechamiento', 14390.5, 99.9], ['merma', 10, 0.1]]);
  const nombre = Object.fromEntries(b.indicadores.map((x) => [x.id, x.nombre]));
  assert.match(`${nombre.seleccionada} ${nombre.extrusion} ${nombre.aprovechamiento} ${nombre.merma}`, /Rendimiento comercial.*Recuperación industrial.*Aprovechamiento total.*Merma real/);
});

test('cierre: producto en proceso con inicial y final, sin diferencias ficticias', () => {
  const f = filas([pesaje('p', 1000)], ...cero('r', 'g', 'm', 'b', 's'));
  const con = (medido: number | null, inicial: number | null, final: number | null) => balanceCaptura(f, 12000, medido, medido != null, { inicial, final });
  const b = con(null, 500, 800);
  assert.deepEqual([b.salidas, b.variacion, b.calculado, b.base, b.diferencia], [13000, 300, 13300, 13000, null], 'lo que quedó en la línea salió del silo, pero no baja el rendimiento');
  assert.equal(b.indicadores[0]!.pct, 92.3);
  assert.deepEqual([con(13300, 500, 800).diferencia, con(13400, 500, 800).diferencia, con(12600, 800, 200).diferencia], [0, 100, 200]);
  assert.deepEqual([con(13400, 500, 800).base, con(13400, 500, 800).grupos.merma_real.kg], [13100, 0], 'la diferencia no se vuelve merma');
  assert.deepEqual([con(null, null, 800).variacion, con(null, null, 800).calculado], [null, 13000], 'con un solo dato no se supone el otro');
  assert.match(alertasCierre(f, con(null, null, 800), 12000, null).join(), /Falta anotar el producto en proceso al inicio/);
  assert.equal(con(null, 0, 0).variacion, 0, 'cero anotado es un dato');
  assert.equal(balanceCaptura(f, 12000, 12900, true).diferencia, -100);
  assert.equal(balanceCaptura(f, 12000, null, true).certeza, 'provisional', 'si se exige medir y falta, sigue provisional');
});

test('cierre: avisos de inconsistencias', () => {
  const f = filas([pesaje('p', 500, 'BB-01'), pesaje('r', 500, 'bb-01'), pesaje('g', 500, 'BB-02')], ...cero('m', 'b', 's'));
  const a = (medido: number | null, plan: number | null) => alertasCierre(f, balanceCaptura(f, 12000, medido), 12000, plan).join('\n');
  assert.match(a(null, null), /^bb-01 aparece dos veces con 500 kg \(Grano partido y Rechazo\)/);
  assert.match(a(13000, null), /500 kg menor que lo que salió/);
  assert.match(a(null, 98), /96,3 %, por debajo de la referencia de 98 %/);
  const z = filas([], ...cero('p', 'r', 'g', 'm', 'b', 's'));
  assert.match(alertasCierre(z, balanceCaptura(z, 12000, null), 12000, 98).join(), /^Todo quedó en cero/);
});

test('cierre: lo registrado se lee de su foto, no del catálogo de hoy', () => {
  const { motivo_id: _m, version: _v, ...uno } = pesaje('p', 800.5, 'BB-01');
  const f = filasRegistradas([{ motivo_id: 'p', motivo: 'Partido (nombre anterior)', clasificacion: 'subproducto_extrusion', estado: 'cantidad', kg: 800.5, silo: 'HIS-01', etapa: null, pesajes: [uno] }], { pesajes: [{ ...uno, motivo_id: 'p', version: 3, lote: 'L-1' }], conceptos: [], historial: [] });
  assert.deepEqual([f[0]!.nombre, f[0]!.clase, f[0]!.pesajes[0]!.lote], ['Partido (nombre anterior)', 'subproducto_extrusion', 'L-1']);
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

test('cierre: las cantidades salen de la base y Monteagudo conserva su formulario', () => {
  const acciones = readFileSync(new URL('../src/app/planta/acciones.ts', import.meta.url), 'utf8');
  const datos = acciones.slice(acciones.indexOf('function datosCierre'), acciones.indexOf('type RespuestaCierre'));
  assert.ok(datos.length > 100 && !/p_captura|merma_/.test(datos));
  const pagina = readFileSync(new URL('../src/app/(panel)/produccion/turnos/cierre/page.tsx', import.meta.url), 'utf8');
  assert.match(pagina, /yac && !cierre \? \(/);
  assert.match(pagina, /accion=\{registrarCierreDia\.bind/);
});
