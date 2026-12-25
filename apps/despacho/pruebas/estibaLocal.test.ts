import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agruparCostos, estibajeNuevo, gruposDeCarga, leerEstibaje, leerPendiente, netoCuadrilla, participanteNuevo, revisarEstibaje, seccionDe, textoLabores, valorPendiente,
  type CostoEstiba, type Estibaje, type Modalidad, type OpcionesEstiba,
} from '../src/lib/estibaLocal.ts';
import { lunesDe, nombreTrabajo, resumenSemana, textoHechos, type CuadrillaLiquidacion } from '../src/lib/estiba.ts';

// Datos ficticios.
const u = (n: number) => `aaaaaaaa-0000-0000-0000-${String(n).padStart(12, '0')}`;
const [A, B, PLANTA, DESCARGA, MANIOBRA, HARINA] = [u(1), u(2), u(3), u(4), u(5), u(6)];
const op: OpcionesEstiba = {
  ve_montos: true,
  cuadrillas: [{ id: A, nombre: 'Cuadrilla A', jefe: 'Jefe A', tipo: 'externa' }, { id: B, nombre: 'Cuadrilla B', jefe: 'Jefe B', tipo: 'externa' }, { id: PLANTA, nombre: 'Planta', jefe: 'Jefe P', tipo: 'planta' }],
  trabajos: [{ id: DESCARGA, nombre: 'Descarga', unidad: 'saco', con_tarifa: true, tarifa: 0.5 }, { id: MANIOBRA, nombre: 'Maniobra', unidad: 'camion', con_tarifa: false, tarifa: null }],
  presentaciones: { saco_50: { con_tarifa: true, tarifa: 0.7 }, saco_40: { con_tarifa: true, tarifa: 0.9 }, big_bag_1200: { con_tarifa: false, tarifa: null }, granel: { con_tarifa: false, tarifa: null } },
};
const grupos = (sacos = 460, presentacion = 'saco_50') => gruposDeCarga([{ producto_id: HARINA, producto: 'Producto A', presentacion, sacos }]);
const clave = grupos()[0]!.clave;
const una = (modalidad: Modalidad, mas = {}): Estibaje => ({ ...estibajeNuevo(), modalidad, participantes: [{ ...participanteNuevo(0, modalidad), ...mas }] });
const mixta = (...p: [Modalidad, string, string][]): Estibaje => ({ ...estibajeNuevo(), modalidad: 'mixta',
  participantes: p.map(([m, quien, n], k) => ({ ...participanteNuevo(k, m), cuadrilla: m === 'cuadrilla' ? quien : '', responsable: m === 'cuadrilla' ? '' : quien, metodo: m === 'mecanizada' ? quien : '', cantidades: { [clave]: n } })) });

test('Estibaje local · los lotes no multiplican: varias líneas iguales son un solo grupo', () => {
  const g = gruposDeCarga([{ producto_id: HARINA, producto: 'Producto A', presentacion: 'saco_50', sacos: 260 }, { producto_id: HARINA, producto: 'Producto A', presentacion: 'saco_50', sacos: 200 }]);
  assert.equal(g.length, 1);
  assert.equal(g[0]!.sacos, 460);
});

test('Estibaje local · una cuadrilla carga todo y genera su pago una vez', () => {
  const r = revisarEstibaje(una('cuadrilla', { cuadrilla: A }), grupos(), op);
  assert.equal(r.error, null);
  assert.equal(r.pagan, 460);
  assert.equal(r.estimado, 322);
  assert.deepEqual(r.datos.participaciones.map((p) => [p.cuadrilla_id, p.cantidad]), [[A, 460]]);
});

test('Estibaje local · carga mixta de 460: 200 + 180 + 80 de planta, solo 380 generan pago', () => {
  const r = revisarEstibaje(mixta(['cuadrilla', A, '200'], ['cuadrilla', B, '180'], ['planta', 'Turno mañana', '80']), grupos(), op);
  assert.equal(r.error, null);
  assert.equal(r.pagan, 380);
  assert.equal(r.estimado, 266);
});

test('Estibaje local · no acepta sacos de menos, de más, negativos ni con decimales', () => {
  assert.match(revisarEstibaje(mixta(['cuadrilla', A, '200'], ['cuadrilla', B, '180']), grupos(), op).error!, /Faltan repartir 80 sacos/);
  assert.match(revisarEstibaje(mixta(['cuadrilla', A, '300'], ['cuadrilla', B, '180']), grupos(), op).error!, /Sobran 20 sacos/);
  assert.match(revisarEstibaje(mixta(['cuadrilla', A, '-5'], ['cuadrilla', B, '465']), grupos(), op).error!, /número entero/);
  assert.match(revisarEstibaje(mixta(['cuadrilla', A, '200,5'], ['cuadrilla', B, '259']), grupos(), op).error!, /número entero/);
  assert.match(revisarEstibaje(mixta(['cuadrilla', A, '200'], ['cuadrilla', A, '260']), grupos(), op).error!, /dos veces/);
});

test('Estibaje local · planta, comprador y máquina no generan pago y piden su dato', () => {
  assert.match(revisarEstibaje(una('planta'), grupos(), op).error!, /responsable/);
  assert.match(revisarEstibaje(una('mecanizada'), grupos(), op).error!, /equipo/);
  assert.match(revisarEstibaje(una('cuadrilla'), grupos(), op).error!, /cuadrilla/);
  assert.match(revisarEstibaje(estibajeNuevo(), grupos(), op).error!, /quién hizo/);
  for (const e of [una('planta', { responsable: 'Turno mañana' }), una('comprador'), una('mecanizada', { metodo: 'Montacargas' })]) {
    const r = revisarEstibaje(e, grupos(), op);
    assert.equal(r.error, null);
    assert.equal(r.pagan, 0);
    assert.equal(r.estimado, 0);
  }
});

test('Estibaje local · sin tarifa se registra, avisa y nunca se cuenta como cero', () => {
  const r = revisarEstibaje(una('cuadrilla', { cuadrilla: A }), grupos(5, 'big_bag_1200'), op);
  assert.equal(r.error, null);
  assert.deepEqual(r.sinTarifa, ['big bag 1.200 kg']);
  assert.equal(r.estimado, null);
});

test('Estibaje local · quien no ve montos no recibe el estimado', () => {
  assert.equal(revisarEstibaje(una('cuadrilla', { cuadrilla: A }), grupos(), { ...op, ve_montos: false }).estimado, null);
});

test('Estibaje local · un trabajo adicional no pasa de los sacos cargados ni se repite', () => {
  const con = (...t: [string, string, string][]) => ({ ...una('cuadrilla', { cuadrilla: A }), trabajos: t.map(([trabajo, cuadrilla, cantidad], k) => ({ clave: k, trabajo, cuadrilla, cantidad })) });
  assert.equal(revisarEstibaje(con([DESCARGA, A, '100']), grupos(), op).estimado, 372);
  assert.match(revisarEstibaje(con([DESCARGA, A, '300'], [DESCARGA, B, '200']), grupos(), op).error!, /no puede pasar de 460/);
  assert.match(revisarEstibaje(con([MANIOBRA, A, ''], [MANIOBRA, A, '']), grupos(), op).error!, /dos veces/);
  assert.deepEqual(revisarEstibaje(con([MANIOBRA, A, '']), grupos(), op).sinTarifa, ['Maniobra']);
  assert.match(revisarEstibaje({ ...estibajeNuevo() }, [], op, false).error!, /Indique quién/);
});

test('Estibaje local · el servidor solo deja pasar datos con forma válida', () => {
  const r = revisarEstibaje({ ...una('cuadrilla', { cuadrilla: A }), efectiva: '2026-12-24T18:30', observaciones: ' dato ' }, grupos(), op);
  const leido = leerEstibaje(JSON.stringify(r.datos));
  assert.equal(leido.ok && leido.datos.efectiva, '2026-12-24T18:30:00-04:00');
  assert.deepEqual(leido.ok && leido.datos, r.datos);
  const con = (c: object) => leerEstibaje(JSON.stringify({ ...r.datos, participaciones: [{ ...r.datos.participaciones[0], ...c }] })).ok;
  assert.equal(con({ cantidad: -5 }), false);
  assert.equal(con({ cantidad: '460' }), false);
  assert.equal(con({ modalidad: 'otra' }), false);
  assert.equal(con({ cuadrilla_id: 'x' }), false);
  assert.equal(leerEstibaje('no es json').ok, false);
  assert.equal(leerEstibaje(null).ok, false);
  const extra = leerEstibaje(JSON.stringify({ ...r.datos, participaciones: [{ ...r.datos.participaciones[0], tarifa: 99, importe: 99 }] }));
  assert.equal(extra.ok && 'tarifa' in extra.datos.participaciones[0]!, false);
});

test('Liquidación · cada trabajo va a su parte del resumen y vuelve con su identificador', () => {
  const p = { asignacion_id: null, cuadrilla_id: A, labor_id: null, ajuste_id: null, origen: 'exportacion', concepto: 'Carga' };
  assert.equal(seccionDe({ ...p }), 'exportacion');
  assert.equal(seccionDe({ ...p, labor_id: B, origen: 'venta_local' }), 'venta_local');
  assert.equal(seccionDe({ ...p, labor_id: B, origen: 'venta_local', concepto: 'Descarga' }), 'adicional');
  assert.equal(seccionDe({ ...p, ajuste_id: B, origen: 'ajuste' }), 'ajuste');
  assert.deepEqual(leerPendiente(valorPendiente({ ...p, asignacion_id: B })), { asignacion_id: B, cuadrilla_id: A });
  assert.deepEqual(leerPendiente(valorPendiente({ ...p, labor_id: B })), { labor_id: B });
  assert.deepEqual(leerPendiente(valorPendiente({ ...p, ajuste_id: B })), { ajuste_id: B });
  assert.equal(leerPendiente('l|x'), null);
});

test('Liquidación · el neto descuenta los anticipos una vez y no vuelve a restar lo pagado', () => {
  assert.equal(netoCuadrilla({ saldo_anterior: 100, anticipos: 50 }, { exportacion: 500, venta_local: 140, adicional: 20, ajuste: -10 }), 700);
});

test('Costos · por venta, por saco y por tonelada, contando también los sacos sin pago', () => {
  const f = (mas: Partial<CostoEstiba>): CostoEstiba => ({ fecha: '2026-12-23', origen: 'venta_local', documento: 'NV-1', cliente: 'Cliente A', producto: 'Producto A', presentacion: 'saco_50', cuadrilla: 'Cuadrilla A', concepto: 'Carga', sacos: 380, kg: 19000, importe: 266, sin_tarifa: false, asignacion_id: null, nota_id: u(9), ...mas });
  const filas = [f({}), f({ cuadrilla: 'Personal de planta', sacos: 80, kg: 4000, importe: 0 }), f({ concepto: 'Descarga', sacos: null, kg: null, importe: 50 })];
  const [g] = agruparCostos(filas, 'documento', lunesDe);
  assert.deepEqual([g!.sacos, g!.importe, g!.porSaco, g!.porTonelada], [460, 316, 0.69, 13.74]);
  assert.equal(agruparCostos(filas, 'cuadrilla', lunesDe).length, 2);
  assert.equal(agruparCostos(filas, 'semana', lunesDe)[0]!.clave, '2026-12-21');
});

test('Semana · las ventas locales cuentan aparte de los camiones', () => {
  const d = { mision: 'NV-1', placa: null, fin_carga: '', unidades: { saco_50: 10 }, monto: 7 };
  const c = { cuadrilla_id: A, nombre: 'A', jefe: 'J', camiones: 1, locales: 1, unidades: { saco_50: 20 }, sin_tarifa: false, total: 14,
    detalle: [{ ...d, asignacion_id: B, mision_id: B }, { ...d, asignacion_id: null, mision_id: null, origen: 'venta_local' as const, origen_id: u(9) }] } satisfies CuadrillaLiquidacion;
  const r = resumenSemana([c], [], {});
  assert.deepEqual([r.camiones, r.locales], [1, 1]);
  assert.equal(textoHechos(2, 1), '2 camiones · 1 trabajo local');
  assert.equal(textoHechos(0, 3), '3 trabajos locales');
  assert.equal(nombreTrabajo(c.detalle[1]!), 'Venta local NV-1');
});

test('Estibaje local · el texto de quién cargó junta los productos de la misma cuadrilla', () => {
  const l = { id: '1', responsable: null, metodo: null, producto: 'A', presentacion: 'saco_50', trabajo: null };
  assert.equal(textoLabores([{ ...l, modalidad: 'cuadrilla', cuadrilla: 'Cuadrilla A', cantidad: 200 }, { ...l, modalidad: 'cuadrilla', cuadrilla: 'Cuadrilla A', cantidad: 60 }, { ...l, modalidad: 'comprador', cuadrilla: null, cantidad: 1 }]),
    'Cuadrilla A: 260 sacos · Personal del comprador: 1 saco');
});
