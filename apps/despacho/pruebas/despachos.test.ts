import { test } from 'node:test';
import assert from 'node:assert/strict';
import { agrupar, aplicarFiltros, atajos, camionesFaltantes, consultaFiltros, leerFiltros, toneladasProgramadas, totales, type CamionDespacho } from '../src/lib/despachos.ts';

const AHORA = Date.parse('2026-12-07T20:00:00-04:00');
const base = (x: Partial<CamionDespacho>): CamionDespacho => ({
  id: 'a1', mision_id: 'm1', salida: '2026-12-07T08:40:00-04:00', etapa: 'en_ruta', toneladas_cargadas: 29.04, toneladas_declaradas: 29,
  ticket_balanza: 'T-1', peso_bruto_kg: 45000, tara_kg: 15960, precinto: null, placa: '1234ABC', transportista_id: 't1', transportista: 'Transportes Uno', chofer: null,
  mision: 'MSN-A1', factura: null, guia: null, dex: null, cliente_id: 'c1', cliente: 'Cliente A', destino_id: 'd1', destino: 'Desaguadero', pais: 'PE',
  pedido: 'PED-1', orden_compra: '4471', incoterm: 'CPT', transbordo: false, sigueEn: [], estado: 'en_ruta', enFronteraDesde: null,
  lineas: [{ producto_id: 'harina', producto: 'Harina integral de soya', presentacion: 'saco_50', lote: 'HI-1203', unidades: 580, kg: 29000 }],
  ...x,
});
const F = (p: Record<string, string | string[]> = {}) => leerFiltros(p, '2026-12-07');

test('un camión con dos productos se cuenta una vez y sus toneladas se reparten por kg', () => {
  const c = base({ toneladas_cargadas: 29, lineas: [
    { producto_id: 'harina', producto: 'Harina', presentacion: 'saco_50', lote: 'H', unidades: 400, kg: 20000 },
    { producto_id: 'soya', producto: 'Soya en grano', presentacion: 'saco_50', lote: 'S', unidades: 180, kg: 9000 },
  ] });
  const filas = aplicarFiltros([c], F());
  const t = totales(filas);
  assert.equal(t.camiones, 1);
  assert.equal(Math.round(t.toneladas * 100) / 100, 29);
  assert.equal(Math.round(filas[0]!.lineas[0]!.toneladas * 100) / 100, 20);
  assert.equal(t.sacos, 580);
  const porProd = agrupar(filas, 'producto');
  assert.equal(porProd.length, 2);
  assert.deepEqual(porProd.map((g) => g.camiones), [1, 1]);
});

test('lo que no está en el filtro de producto no suma y queda como «fuera del filtro»', () => {
  const c = base({ toneladas_cargadas: 29, lineas: [
    { producto_id: 'harina', producto: 'Harina', presentacion: 'saco_50', lote: 'H', unidades: 400, kg: 20000 },
    { producto_id: 'soya', producto: 'Soya en grano', presentacion: 'saco_50', lote: 'S', unidades: 180, kg: 9000 },
  ] });
  const filas = aplicarFiltros([c], F({ prod: 'harina' }));
  const t = totales(filas);
  assert.equal(Math.round(t.toneladas * 100) / 100, 20);
  assert.equal(t.sacos, 400);
  assert.equal(t.fuera.length, 1);
  assert.equal(t.fuera[0]!.producto, 'Soya en grano');
  assert.equal(t.fuera[0]!.sacos, 180);
  assert.deepEqual(t.fuera[0]!.junto, ['harina']);
  // Un camión que solo lleva productos fuera del filtro no aparece.
  assert.equal(aplicarFiltros([c], F({ prod: 'otro' })).length, 0);
});

test('sin ticket suma el peso previsto y lo separa del pesado; entra en «Para revisar»', () => {
  const pesado = base({});
  const previsto = base({ id: 'a2', ticket_balanza: null, peso_bruto_kg: null, toneladas_cargadas: null, toneladas_declaradas: 29 });
  const filas = aplicarFiltros([pesado, previsto], F(), AHORA);
  const t = totales(filas);
  assert.equal(Math.round(t.pesadas * 100) / 100, 29.04);
  assert.equal(t.previstas, 29);
  assert.equal(t.sinTicket, 1);
  assert.match(filas.find((x) => x.id === 'a2')!.revisar[0]!, /sin ticket/);
  assert.equal(filas.find((x) => x.id === 'a1')!.revisar.length, 0);
});

test('en frontera más de 2 días entra en «Para revisar»; 1 día no', () => {
  const tres = base({ estado: 'en_frontera', enFronteraDesde: '2026-12-04T18:00:00-04:00' });
  const uno = base({ id: 'a2', estado: 'en_frontera', enFronteraDesde: '2026-12-06T18:00:00-04:00' });
  const filas = aplicarFiltros([tres, uno], F(), AHORA);
  assert.match(filas.find((x) => x.id === 'a1')!.revisar[0]!, /frontera desde hace 3 días/);
  assert.equal(filas.find((x) => x.id === 'a2')!.revisar.length, 0);
});

test('filtros de cliente, destino, país, transportista y estado son por camión', () => {
  const a = base({});
  const b = base({ id: 'a2', cliente_id: 'c2', destino_id: 'd2', pais: 'BO', transportista_id: 't2', estado: 'entregado' });
  assert.deepEqual(aplicarFiltros([a, b], F({ cli: 'c2' })).map((x) => x.id), ['a2']);
  assert.deepEqual(aplicarFiltros([a, b], F({ dest: ['d1', 'd2'] })).length, 2);
  assert.deepEqual(aplicarFiltros([a, b], F({ pais: 'PE' })).map((x) => x.id), ['a1']);
  assert.deepEqual(aplicarFiltros([a, b], F({ transp: 't2' })).map((x) => x.id), ['a2']);
  assert.deepEqual(aplicarFiltros([a, b], F({ estado: 'entregado' })).map((x) => x.id), ['a2']);
});

test('contra lo programado usa los mismos filtros y un camión = 29 t', () => {
  const prog = [
    { id: 'e1', toneladas: 145, cliente_id: 'c1', producto_id: 'harina', destino_id: 'd1', pais: 'PE', presentacion: 'Sacos de 50 kg' },
    { id: 'e2', toneladas: 135, cliente_id: 'c2', producto_id: 'harina', destino_id: 'd2', pais: 'BO', presentacion: 'Granel' },
  ];
  assert.equal(toneladasProgramadas(prog, F()), 280);
  assert.equal(toneladasProgramadas(prog, F({ cli: 'c1' })), 145);
  assert.equal(toneladasProgramadas(prog, F({ presentacion: 'granel' })), 135);
  assert.equal(camionesFaltantes(252.4, 280), 1);
  assert.equal(camionesFaltantes(300, 280), 0);
});

test('fechas: por defecto esta semana; un rango a mano no coincide con ningún atajo', () => {
  const f = F();
  assert.equal(f.desde, '2026-12-07'); // lunes
  assert.equal(f.hasta, '2026-12-07');
  const a = atajos('2026-12-07');
  assert.deepEqual(a.map((x) => x.id), ['hoy', 'ayer', 'semana', 'mes', 'anterior']);
  assert.deepEqual(a.find((x) => x.id === 'anterior'), { id: 'anterior', texto: 'Mes anterior', desde: '2026-11-01', hasta: '2026-11-30' });
  const aMano = F({ desde: '2026-12-02', hasta: '2026-12-05' });
  assert.ok(!a.some((x) => x.desde === aMano.desde && x.hasta === aMano.hasta));
  // El futuro no entra y el orden se corrige.
  assert.deepEqual([F({ desde: '2026-12-09', hasta: '2026-12-01' }).desde, F({ desde: '2026-12-09', hasta: '2026-12-01' }).hasta], ['2026-12-01', '2026-12-07']);
});

test('la consulta de la URL conserva los filtros y agrega productos', () => {
  const f = F({ prod: 'harina', cli: ['c1', 'c2'], agrupar: 'cliente' });
  const q = new URLSearchParams(consultaFiltros(f, { productos: ['harina', 'soya'] }));
  assert.deepEqual(q.getAll('prod'), ['harina', 'soya']);
  assert.deepEqual(q.getAll('cli'), ['c1', 'c2']);
  assert.equal(q.get('agrupar'), 'cliente');
  assert.equal(new URLSearchParams(consultaFiltros(f, { agrupar: 'producto' })).get('agrupar'), null);
});
