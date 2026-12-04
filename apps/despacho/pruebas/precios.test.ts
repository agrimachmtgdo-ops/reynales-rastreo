import { test } from 'node:test';
import assert from 'node:assert/strict';
import { celdaPrecio, columnasIncoterm, margen, sumarDias, type PrecioRef } from '../src/lib/precios.ts';

const P = (x: Partial<PrecioRef>): PrecioRef => ({
  id: 'x', producto_id: 'a', incoterm: 'FCA', precio_lista: 520, precio_piso: 505, vigente_desde: '2026-12-01', vigente_hasta: null,
  nota: null, creado_en: '2026-12-01T10:00:00Z', creado_por: null, ...x,
});
const HOY = '2026-12-04';

test('sin precios la celda queda «sin»', () => {
  assert.equal(celdaPrecio([], HOY).estado, 'sin');
});

test('precio abierto es vigente; el historial va del más nuevo al más antiguo', () => {
  const c = celdaPrecio([P({ id: 'v', vigente_desde: '2026-11-01', vigente_hasta: '2026-11-30' }), P({ id: 'n' })], HOY);
  assert.equal(c.estado, 'vigente');
  assert.equal(c.precio?.id, 'n');
  assert.deepEqual(c.historial.map((p) => p.id), ['n', 'v']);
});

test('vence dentro de 15 días se avisa, salvo que ya haya uno cargado para después', () => {
  const vence = P({ id: 'v', vigente_hasta: '2026-12-15' });
  assert.equal(celdaPrecio([vence], HOY).estado, 'vence');
  assert.equal(celdaPrecio([vence, P({ id: 's', vigente_desde: '2026-12-16' })], HOY).estado, 'vigente');
  assert.equal(celdaPrecio([P({ vigente_hasta: '2026-12-31' })], HOY).estado, 'vigente');
});

test('sin vigente pero con uno futuro, la celda es «proximo»', () => {
  const c = celdaPrecio([P({ id: 'f', vigente_desde: '2026-12-10' }), P({ id: 'g', vigente_desde: '2027-01-01' })], HOY);
  assert.equal(c.estado, 'proximo');
  assert.equal(c.precio?.id, 'f');
});

test('columnas: FCA, CPT y FOB siempre; otros solo si tienen precio, en orden de Incoterms', () => {
  assert.deepEqual(columnasIncoterm([]), ['FCA', 'CPT', 'FOB']);
  assert.deepEqual(columnasIncoterm([P({ incoterm: 'DAP' }), P({ incoterm: 'EXW' })]), ['EXW', 'FCA', 'CPT', 'DAP', 'FOB']);
});

test('margen y fechas', () => {
  assert.equal(margen(P({})), 15);
  assert.equal(margen(P({ precio_piso: null })), null);
  assert.equal(sumarDias('2026-12-25', 15), '2027-01-09');
});

test('avisos: vence sin siguiente y venció sin reemplazo en los últimos 15 días', async () => {
  const { avisosPrecio, cambioPct } = await import('../src/lib/precios.ts');
  const av = avisosPrecio([
    P({ id: '1', producto_id: 'a', incoterm: 'FCA', vigente_hasta: '2026-12-15' }),
    P({ id: '2', producto_id: 'a', incoterm: 'CPT', vigente_desde: '2026-11-01', vigente_hasta: '2026-11-30' }),
    P({ id: '3', producto_id: 'b', incoterm: 'FCA', vigente_desde: '2026-09-01', vigente_hasta: '2026-10-01' }),
    P({ id: '4', producto_id: 'b', incoterm: 'CPT' }),
  ], HOY);
  assert.deepEqual(av.map((a) => `${a.producto_id}${a.incoterm}${a.tipo}`), ['aCPTvencio', 'aFCAvence']);
  assert.equal(cambioPct(520, 535)?.toFixed(1), '2.9');
  assert.equal(cambioPct(null, 535), null);
});

test('cotizado frente a lista: lista del día de emisión, descuento ponderado y bajo piso', async () => {
  const { cotizadoFrenteALista, listaEnFecha } = await import('../src/lib/precios.ts');
  const base = { nota: null, creado_por: null, precio_piso: 500 };
  const precios = [
    { ...base, id: 'a', producto_id: 'P', incoterm: 'FCA', precio_lista: 510, vigente_desde: '2026-11-01', vigente_hasta: '2026-11-15', creado_en: '2026-11-01' },
    { ...base, id: 'b', producto_id: 'P', incoterm: 'FCA', precio_lista: 520, vigente_desde: '2026-11-16', vigente_hasta: null, creado_en: '2026-11-16' },
  ];
  assert.equal(listaEnFecha(precios, 'P', 'FCA', '2026-11-10'), 510);
  assert.equal(listaEnFecha(precios, 'P', 'FCA', '2026-11-20'), 520);
  assert.equal(listaEnFecha(precios, 'P', 'CPT', '2026-11-20'), null);
  const l = (id: string, fecha: string, t: number, neto: number, inc = 'FCA') =>
    ({ cotizacion_id: id, comercial_id: 'c', aprobada: id === 'q1', incoterm: inc, fecha, producto_id: 'P', toneladas: t, neto, piso: 500 });
  const [g] = cotizadoFrenteALista([l('q1', '2026-11-10', 100, 510), l('q2', '2026-11-20', 100, 494), l('q3', '2026-11-20', 50, 480, 'CPT')], precios, () => 'todo');
  assert.equal(g!.cotizaciones, 3);
  assert.equal(g!.toneladas, 250);
  assert.equal(g!.sinLista, 1);
  assert.equal(g!.bajoPiso, 2);
  assert.equal(g!.aprobadas, 1);
  assert.equal(g!.usdBajoLista, 2600);
  // (510·100 + 494·100 − 510·100 − 520·100) / (510·100 + 520·100) = −2,52 %
  assert.ok(Math.abs(g!.descuentoPct! - (-2600 / 103000) * 100) < 1e-9);
});

test('M4a · columnas por Incoterm y lugar; los de uso diario sin precio salen sin lugar', async () => {
  const { columnasPrecio, deColumna, clavePrecio, leerClavePrecio } = await import('../src/lib/precios.ts');
  const nombres: Record<string, string> = { pe: 'Desaguadero (Perú)', yac: 'Planta Yacuiba', puno: 'Puno' };
  const precios = [
    P({ id: '1', incoterm: 'CPT', lugar_id: 'puno' }), P({ id: '2', incoterm: 'CPT', lugar_id: 'pe' }),
    P({ id: '3', incoterm: 'FCA', lugar_id: 'yac' }), P({ id: '4', incoterm: 'CPT', lugar_id: 'pe', vigente_desde: '2026-11-01' }),
  ];
  const cols = columnasPrecio(precios, (id) => nombres[id] ?? id);
  assert.deepEqual(cols.map((c) => c.clave), ['FCA@yac', 'CPT@pe', 'CPT@puno', 'FOB@']);
  assert.deepEqual(deColumna(precios, cols[1]!).map((p) => p.id), ['2', '4']);
  assert.equal(clavePrecio('FOB', null), 'FOB@');
  assert.deepEqual(leerClavePrecio('CPT@pe'), { incoterm: 'CPT', lugar_id: 'pe' });
  assert.deepEqual(leerClavePrecio('FOB@'), { incoterm: 'FOB', lugar_id: null });
});

test('M4a · lugar habitual por Incoterm, avisos por lugar y lista del lugar de la cotización', async () => {
  const { lugaresHabituales, avisosPrecio, listaEnFecha, etiquetaLugar } = await import('../src/lib/precios.ts');
  const precios = [
    P({ id: '1', incoterm: 'CPT', lugar_id: 'pe', precio_lista: 510 }), P({ id: '2', producto_id: 'b', incoterm: 'CPT', lugar_id: 'pe' }),
    P({ id: '3', incoterm: 'CPT', lugar_id: 'puno', precio_lista: 560, vigente_hasta: '2026-12-10' }),
  ];
  assert.deepEqual(lugaresHabituales(precios), { CPT: 'pe' });
  const avisos = avisosPrecio(precios, HOY);
  assert.equal(avisos.length, 1);
  assert.equal(avisos[0]!.lugar_id, 'puno');
  assert.equal(listaEnFecha(precios, 'a', 'CPT', HOY, 'pe'), 510);
  assert.equal(listaEnFecha(precios, 'a', 'CPT', HOY, 'puno'), 560);
  assert.equal(listaEnFecha(precios, 'a', 'CPT', HOY, 'bo'), null);
  assert.equal(etiquetaLugar({ nombre: 'Paso fronterizo Desaguadero', pais: 'BO', tipo: 'frontera' }), 'Paso fronterizo Desaguadero (Bolivia)');
  assert.equal(etiquetaLugar({ nombre: 'Desaguadero (Perú)', pais: 'PE', tipo: 'destino' }), 'Desaguadero (Perú)');
});
