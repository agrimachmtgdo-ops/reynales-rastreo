import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularRecibido, categoriaDe, detalleEnvases, leerFiltrosExistencias, leerPesos, partesLote, porVerificar, resumirExistencias, textoDiferencia, type LoteExistencia, type Recibido } from '../src/lib/almacenes.ts';
import { cambioDeLugar, notaApertura, resultadoLote, type LoteComparado } from '../src/lib/inventarioFisico.ts';
import { aplicaConteoCiego, descargaConSaldos, leerSaldosAlmacen } from '../src/lib/conteoCiego.ts';
import { circuitosCarga } from '../src/lib/circuitosCarga.ts';
import { calcularKardex, constanciaMovimiento, leerFiltrosKardex, movimientosDelAlcance, recorridoMovimiento, resumenPorLote, type MovimientoKardex, type UbicacionKardex } from '../src/lib/kardexLotes.ts';
import { permisosDe } from '../src/lib/perfiles.ts';
import { puedeAbrir } from '../src/lib/accesoPantallas.ts';

// Datos inventados.
const A = '00000000-0000-4000-8000-00000000000a', B = '00000000-0000-4000-8000-00000000000b';
const lote = (x: Partial<LoteExistencia>): LoteExistencia => ({
  lote_id: x.codigo ?? 'l', codigo: 'L-1', producto_id: 'p1', producto: 'Harina', base_id: 'p1', base: 'Harina', calibre: null, clase: 'terminado', tipo_material: 'terminado', presentacion: 'saco_50', kg_unidad: 50, estado: 'liberado', vence: null,
  fecha_produccion: null, silo: null, silo_id: null, nave: null, kg: 0, unidades: 0, lugares: [], parciales_sin_lugar: [], entrega_kg: 0, entrega_unidades: 0, directa_kg: 0, directa_unidades: 0, origen_por_confirmar: false,
  patio_kg: 0, retenido_kg: 0, reservado_kg: 0, disponible_kg: 0, impedimento: null, comprobado: null, ...x });
const sector = (id: string, kg: number, unidades: number, parciales: { id: string; kg: number }[] = []) => ({ sector_id: id, nave: 'Nave 1', sector: id === A ? 'Norte' : 'Sur', kg, unidades, parciales });
const sin = leerFiltrosExistencias({});

test('cada kilo está en un solo lugar y lo no ubicado se dice', () => {
  const l = lote({ kg: 1000, unidades: 20, nave: 'Nave 2', lugares: [sector(A, 500, 10)], entrega_kg: 250, entrega_unidades: 5 });
  const p = partesLote(l);
  assert.deepEqual(p.map((x) => [x.tipo, x.kg, x.unidades]), [['sector', 500, 10], ['entrega', 250, 5], ['nave', 250, 5]]);
  assert.equal(p[2]!.lugar, 'Nave 2, sector por confirmar');
  assert.equal(partesLote(lote({ kg: 50, unidades: 1 }))[0]!.lugar, 'Ubicación por confirmar');
  assert.equal(partesLote(lote({ kg: 900, unidades: null, presentacion: 'granel', silo: 'S-1' }))[0]!.lugar, 'Silo S-1');
});

test('kilos que no corresponden a los envases quedan por verificar, sin afirmar completos', () => {
  const l = lote({ kg: 970, unidades: 20 });
  assert.match(porVerificar(l)[0]!, /^Conteo pendiente/);
  assert.match(detalleEnvases(l, partesLote(l)[0]!), /por contar$/);
  const ok = lote({ kg: 470, unidades: 10, lugares: [sector(A, 470, 10, [{ id: 'x', kg: 20 }])] });
  assert.deepEqual(porVerificar(ok), []);
  assert.equal(detalleEnvases(ok, partesLote(ok)[0]!), '9 sacos de 50 kg + 1 parcial (20 kg)');
  assert.match(porVerificar(lote({ kg: -5, unidades: 0 }))[0]!, /negativo/);
});

test('existencias por producto base; la soya para leche por calibre y aparte de la industrial', () => {
  const soya = { base_id: 'soya', base: 'Soya en grano' };
  const lotes = [lote({ codigo: 'H-1', kg: 1000, unidades: 20 }), lote({ codigo: 'H-2', kg: 3000, unidades: null, presentacion: 'granel', silo: 'S-1' }),
    lote({ codigo: 'C-1', ...soya, producto_id: 'c1', producto: 'Soya C-1', calibre: 'C-1', kg: 500, unidades: 10 }), lote({ codigo: 'C-2', ...soya, producto_id: 'c2', producto: 'Soya C-2', calibre: 'C-2', kg: 700, unidades: 14 }),
    lote({ codigo: 'I-1', producto_id: 'ind', producto: 'Soya industria', base_id: 'ind', base: 'Soya industria', tipo_material: 'materia_prima', clase: 'materia_prima', presentacion: 'granel', unidades: null, silo: 'S-2', kg: 9000, patio_kg: 0 })];
  const r = resumirExistencias(lotes, sin);
  assert.deepEqual(r.filas.map((f) => f.nombre), ['Soya industria', 'Harina', 'Soya C-1', 'Soya C-2']);
  assert.deepEqual([r.filas[1]!.granelKg, r.filas[1]!.envasadoKg, r.filas[1]!.totalKg], [3000, 1000, 4000]);
  assert.equal(r.totalKg, 14200);
  assert.equal(resumirExistencias(lotes, { ...sin, categoria: 'materia' }).totalKg, 9000, 'el subtotal sigue al filtro');
  assert.equal(resumirExistencias(lotes, { ...sin, q: 'c-2' }).totalKg, 700);
});

test('filtrar por lugar recorta el lote; lo cargado sin salida no entra en el total', () => {
  const l = lote({ kg: 1000, unidades: 20, patio_kg: 300, lugares: [sector(A, 600, 12), sector(B, 400, 8)] });
  assert.equal(resumirExistencias([l], { ...sin, ubicacion: `sector:${B}` }).totalKg, 400);
  assert.equal(resumirExistencias([l], { ...sin, ubicacion: 'nave:Nave 1' }).totalKg, 1000);
  assert.deepEqual([resumirExistencias([l], sin).totalKg, resumirExistencias([l], sin).patioKg], [1000, 300]);
  assert.equal(resumirExistencias([l], { ...sin, ubicacion: 'silo:S-9' }).filas.length, 0);
});

test('categorías del catálogo', () => {
  assert.deepEqual(['materia_prima', 'aditivo', 'terminado', 'subproducto', 'merma'].map((x) => categoriaDe(x, '')), ['materia', 'ingrediente', 'terminado', 'descarte', 'descarte']);
});

test('lo recibido: nominal, muestra y pesaje individual', () => {
  const b: Recibido = { metodo: 'nominal', completos: 10, parciales: [20], pesos: [], totalKg: null, muestraN: null, muestraKg: null };
  assert.deepEqual(calcularRecibido(b, 50), { unidades: 11, kg: 520, error: null });
  assert.equal(calcularRecibido({ ...b, parciales: [] }, 50, { unidades: 10, kg: 487.5 }).kg, 487.5, 'el nominal no mide: conserva los kilos del libro');
  assert.equal(calcularRecibido({ ...b, metodo: 'muestreo', muestraN: 5, muestraKg: 249 }, 50).kg, 518, 'la muestra se extrapola una vez y el parcial se suma aparte');
  assert.ok(calcularRecibido({ ...b, metodo: 'muestreo', muestraN: 11, muestraKg: 500 }, 50).error);
  assert.match(calcularRecibido({ ...b, metodo: 'individual', pesos: [50, 50] }, 50).error!, /2 pesos y 11 envases/);
  assert.equal(calcularRecibido({ ...b, metodo: 'individual', totalKg: 515 }, 50).kg, 515, 'el parcial ya está dentro del total');
  assert.ok(calcularRecibido({ ...b, completos: 0, parciales: [] }, 50).error);
  assert.deepEqual(leerPesos('49,8 50;50,2'), [49.8, 50, 50.2]);
  assert.equal(leerPesos('50 x'), null);
  assert.equal(textoDiferencia('saco_50', -1, -50), 'faltan 1 saco de 50 kg y faltan 50 kg');
});

let n = 0;
const ubi = (m: string, sector_id: string | null, kg: number, unidades: number, estado = 'confirmada'): UbicacionKardex => ({ movimiento_id: m, sector_id, lugar: sector_id === A ? 'Nave 1 · Norte' : sector_id ? 'Nave 1 · Sur' : null, kg, unidades,
  operacion: { documento: 'Traslado de Nave 1', tipo: 'transferencia', metodo: 'registrado', estado, modalidad: 'unico', posicion: null, ocurrido_en: '2026-12-10T10:00:00Z', anulada_en: null, motivo_anulacion: null, entrego: null, recibio: 'Persona Uno', anulo: null } });
const mov = (tipo: string, kg: number, creado_en: string, lugares: [string | null, number, number][] = [], extra: Partial<MovimientoKardex> = {}): MovimientoKardex => { const id = `m${++n}`; return {
  id, lote_id: 'l', tipo, motivo_tipo: null, unidades: kg / 50, kg, motivo: null, creado_en, registrado_por: 'u1', usuario: null, lote: { codigo: 'L-1', presentacion: 'saco_50', clase: 'terminado', producto_id: 'p', producto: { nombre: 'Harina' } }, asignacion: null, evento: null,
  lugares: lugares.map(([s, k, u]) => ubi(id, s, k, u)), ...extra }; };
const movs = [mov('produccion', 1000, '2026-12-01T10:00:00Z', [[A, 1000, 20]]), mov('traslado', 400, '2026-12-10T15:00:00Z', [[B, 400, 8]]), mov('traslado', -400, '2026-12-10T15:00:00Z', [[A, -400, -8]]),
  mov('carga', -300, '2026-12-11T10:00:00Z', [[A, -300, -6]], { nota: { codigo: 'NL-9' } })];
const f = leerFiltrosKardex({ desde: '2026-12-05', hasta: '2026-12-15' }, '2026-12-15');

test('kardex: un traslado es una fila, no cambia el saldo ni las entradas', () => {
  const { filas, totales } = calcularKardex(movs, f);
  assert.equal(filas.length, 2);
  assert.deepEqual(filas.map((x) => x.saldoKg), [700, 1000]);
  assert.deepEqual(totales.base, { inicialKg: 1000, entradasKg: 0, salidasKg: 300, ajustesKg: 0, finalKg: 700 });
  assert.deepEqual(recorridoMovimiento(filas[1]!.m), { origen: 'Nave 1 · Norte', destino: 'Nave 1 · Sur' });
  assert.deepEqual(recorridoMovimiento(filas[0]!.m), { origen: 'Nave 1 · Norte', destino: 'Nota NL-9' });
  assert.equal(constanciaMovimiento(filas[1]!.m).tardio, true, 'ocurrió cinco horas antes de registrarse');
  assert.equal(resumenPorLote(movs, f)[0]!.entradasKg, 0);
});

test('kardex por sector: el traslado entra y sale, y cada lugar cuadra con el total', () => {
  const en = (u: string) => calcularKardex(movs, { ...f, ubicacion: u }).totales.base;
  assert.deepEqual(en(`sector:${A}`), { inicialKg: 1000, entradasKg: 0, salidasKg: 700, ajustesKg: 0, finalKg: 300 });
  assert.deepEqual(en(`sector:${B}`), { inicialKg: 0, entradasKg: 400, salidasKg: 0, ajustesKg: 0, finalKg: 400 });
  assert.equal(movimientosDelAlcance(movs, 'sin').length, 0);
});

test('kardex: filtrar por tipo o referencia no cambia el saldo; la hora sí corta el período', () => {
  const { filas, totales } = calcularKardex(movs, { ...f, referencia: 'nl-9' });
  assert.equal(filas.length, 1);
  assert.equal(totales.base.finalKg, 700);
  assert.equal(calcularKardex(movs, { ...f, tipo: 'ajuste' }).totales.base.salidasKg, 300);
  const h = leerFiltrosKardex({ desde: '2026-12-05', hasta: '2026-12-11', hasta_hora: '05:59' }, '2026-12-15');
  assert.equal(calcularKardex(movs, h).totales.base.finalKg, 1000, 'la carga fue a las 06:00 de La Paz');
});

test('inventario: apertura completa, vacío no es sin contar y cambio de sector', () => {
  assert.ok('error' in notaApertura({ alcance: 'Toda la planta', contadores: 'Equipo uno', pendientes: 2, tratamiento: '' }));
  assert.match((notaApertura({ alcance: 'Toda la planta', contadores: 'Equipo uno', pendientes: 2, tratamiento: 'Se cuenta aparte' }) as { nota: string }).nota, /En curso \(2\)/);
  const c: LoteComparado = { lote_id: 'l', codigo: 'L-1', producto: 'Harina', contado_unidades: 0, libro_unidades: 10, diferencia_unidades: -10, contado_kg: 0, libro_kg: 500, diferencia_kg: -500, reconteo_unidades: null, reconteo_kg: null, sectores: [] };
  assert.equal(resultadoLote(c).texto, 'Diferencia de envases');
  assert.equal(resultadoLote({ ...c, contado_kg: null }).texto, 'Sin peso');
  const falta = { ...c, contado_unidades: 4, diferencia_unidades: -6, contado_kg: 200, diferencia_kg: -300, sectores: [{ nave: 'N', sector: 'A', contado_unidades: 4, contado_kg: 200, libro_unidades: 4, libro_kg: 200 }, { nave: 'N', sector: 'B', contado_unidades: null, contado_kg: null, libro_unidades: 6, libro_kg: 300 }] };
  assert.equal(resultadoLote(falta).texto, 'Conteo incompleto');
  const igual = { ...c, contado_unidades: 10, diferencia_unidades: 0, contado_kg: 500, diferencia_kg: 0, sectores: [{ nave: 'N', sector: 'A', contado_unidades: 10, contado_kg: 500, libro_unidades: 4, libro_kg: 200 }, { nave: 'N', sector: 'B', contado_unidades: null, contado_kg: null, libro_unidades: 6, libro_kg: 300 }] };
  assert.equal(resultadoLote(igual).texto, 'Coincide');
  assert.ok(cambioDeLugar(igual));
});

test('conteo a ciegas: quien cuenta no ve saldos; una base sin migrar sigue igual; un fallo no los muestra', () => {
  assert.equal(aplicaConteoCiego(permisosDe(['almacen'])), true);
  assert.equal(aplicaConteoCiego(permisosDe(['produccion'])), false);
  assert.equal(aplicaConteoCiego(permisosDe(['comercial'])), false);
  assert.equal(leerSaldosAlmacen({ data: null, error: { code: 'PGRST202' } }), 'visibles');
  assert.equal(leerSaldosAlmacen({ data: null, error: { code: '57014' } }), 'sin_respuesta');
  assert.equal(leerSaldosAlmacen({ data: false, error: null }), 'en_conteo');
  for (const r of ['/lotes/exportar', '/lotes/movimientos/pdf', '/lotes/resumen/exportar', '/lotes/inventario/exportar']) assert.ok(descargaConSaldos(r), r);
});

test('preparación y carga: cada quien ve solo su circuito', () => {
  const ids = (p: Parameters<typeof circuitosCarga>) => circuitosCarga(...p).map((c) => c.id).join(' ');
  assert.equal(ids([permisosDe(['almacen']), true, 'exportacion']), 'exportacion local');
  assert.equal(ids([permisosDe(['almacen']), false, 'exportacion']), 'exportacion');
  assert.equal(ids([permisosDe(['almacen'], ['despacho']), true, 'local']), 'local');
  assert.equal(ids([permisosDe(['tesoreria']), true, 'local']), 'local');
});

test('almacenes: quién abre cada pantalla nueva', () => {
  const abren = (r: string) => (['administrador', 'gerencia', 'comercial', 'logistica', 'almacen', 'produccion', 'tesoreria'] as const).filter((x) => puedeAbrir(r, permisosDe([x]))).join(' ');
  for (const r of ['existencias', 'movimientos', 'inventario']) assert.equal(abren(`/almacen/${r}`), 'administrador gerencia logistica almacen produccion', r);
});
