import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
import type { PedidoCartera } from '../src/lib/cartera.ts';

// cartera.ts importa './pedidos' sin extensión (estilo Next): se resuelve agregando «.ts».
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(especificador, contexto, siguiente) {
  try { return await siguiente(especificador, contexto); }
  catch (e) {
    if (especificador.startsWith('.') && !especificador.endsWith('.ts')) return siguiente(especificador + '.ts', contexto);
    throw e;
  }
}`));
const { resumenDespacho } = await import('../src/lib/pedidos.ts');
const { calcularPedido } = await import('../src/lib/cartera.ts');

const HOY = '2026-12-02';
const pesado = (tn: number, etapa = 'en_ruta', tramo = 1) => ({ etapa, tramo, toneladas_cargadas: tn, toneladas_declaradas: null, ticket_balanza: 'T1', peso_bruto_kg: 45000 });
const pedido = (p: Partial<PedidoCartera> & Pick<PedidoCartera, 'toneladas' | 'envios'>): PedidoCartera => ({
  id: 'p', codigo: 'PED-X', orden_compra: null, estado: 'en_ejecucion', incoterm: 'CPT', entrega_hasta: '2026-12-31',
  cliente_id: 'c', cliente: 'Cliente', producto: 'Harina', destino: 'Desaguadero', ...p,
});
const envio = (numero: number, toneladas: number, carga: string | null, entrega: string, camiones: ReturnType<typeof pesado>[] = [], necesarios: number | null = null, estado = 'pendiente') =>
  ({ id: `e${numero}`, numero, toneladas, fecha_carga_planificada: carga, entrega_vigente: entrega, estado, camiones_necesarios: necesarios, camiones });

test('programado al 100 % no es despachado: sin camiones salidos el saldo es todo lo pedido', () => {
  const c = calcularPedido(pedido({ toneladas: 145, entrega_hasta: '2026-12-12', envios: [envio(1, 145, '2026-12-07', '2026-12-10')] }), HOY);
  assert.equal(c.programadas, 145);
  assert.equal(c.enviadas, 0);
  assert.equal(c.saldo, 145);
  assert.equal(c.enRiesgo, false);
});

test('E & I Cari: 60 t en camino, carga mañana con 1 de 3 camiones y entrega después del límite', () => {
  const c = calcularPedido(pedido({
    toneladas: 150, entrega_hasta: '2026-12-05', envios: [
      envio(1, 60, '2026-12-01', '2026-12-05', [pesado(30.02), pesado(30.03)], 2, 'en_curso'),
      envio(2, 90, '2026-12-03', '2026-12-07', [{ ...pesado(0, 'programado'), toneladas_cargadas: null, ticket_balanza: null, peso_bruto_kg: null }], 3),
    ],
  }), HOY);
  assert.equal(Math.round(c.enviadas * 100) / 100, 60.05);
  assert.equal(c.entregadas, 0);
  assert.equal(Math.round(c.saldo * 100) / 100, 89.95);
  assert.equal(c.enRiesgo, true);
  assert.match(c.riesgos.join('|'), /Envío 2: Carga mañana con 1 de 3 camiones asignados/);
  assert.match(c.riesgos.join('|'), /Envío 2: Entrega 07\/12, después de la fecha límite \(05\/12\)/);
});

test('Molinos: 1 de 5 camiones entregado, carga atrasada y envío 2 después del límite', () => {
  const c = calcularPedido(pedido({
    toneladas: 290, entrega_hasta: '2026-12-07', envios: [
      envio(1, 145, '2026-11-30', '2026-12-04', [pesado(28.98, 'entregado')], 5, 'en_curso'),
      envio(2, 145, '2026-12-07', '2026-12-11'),
    ],
  }), HOY);
  assert.equal(c.entregadas, 28.98);
  assert.equal(Math.round(c.saldo * 100) / 100, 261.02);
  assert.match(c.riesgos[0], /Envío 1: Carga del 30\/11 atrasada: salieron 1 de 5 camiones/);
  assert.match(c.riesgos[1], /Envío 2: Entrega 11\/12/);
});

test('PIL: carga mañana sin camión asignado', () => {
  const c = calcularPedido(pedido({ toneladas: 435, entrega_hasta: '2027-01-29', envios: [envio(1, 29, '2026-12-03', '2026-12-04', [], 1)] }), HOY);
  assert.deepEqual(c.riesgos, ['Envío 1: Carga mañana sin camión asignado']);
});

test('fecha límite vencida con saldo', () => {
  const c = calcularPedido(pedido({ toneladas: 100, entrega_hasta: '2026-11-30', envios: [envio(1, 100, null, '2026-11-29', [], 4)] }), HOY);
  assert.match(c.riesgos[0], /Fecha límite vencida \(30\/11\/2026\) con 100 t por enviar/);
});

test('transbordo: el camión del tramo 1 que llegó a El Alto sigue en camino', () => {
  const r = resumenDespacho(29, 1, [pesado(29, 'entregado', 1), { etapa: 'en_ruta', tramo: 2, toneladas_cargadas: null, toneladas_declaradas: 29 }]);
  assert.equal(r.enviadas, 29);
  assert.equal(r.entregadas, 0);
  assert.equal(r.enCamino, 29);
  assert.equal(r.conTransbordo, true);
});

test('transbordo: entregado = toneladas declaradas del último tramo', () => {
  const r = resumenDespacho(58, 2, [pesado(29, 'entregado', 1), pesado(29, 'entregado', 1),
    { etapa: 'entregado', tramo: 2, toneladas_cargadas: null, toneladas_declaradas: 30 },
    { etapa: 'en_ruta', tramo: 2, toneladas_cargadas: null, toneladas_declaradas: 28 }]);
  assert.equal(r.entregadas, 30);
  assert.equal(r.enCamino, 28);
});

test('peso previsto sin ticket de balanza se marca estimado', () => {
  const r = resumenDespacho(60, 2, [pesado(30), { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 30, ticket_balanza: null, peso_bruto_kg: null }]);
  assert.equal(r.enviadas, 60);
  assert.equal(r.estimados, 1);
  assert.equal(r.tnEstimadas, 30);
  assert.equal(r.sinPeso, 0);
});

test('camión sin peso: se estima con las toneladas del envío entre los camiones necesarios', () => {
  const r = resumenDespacho(90, 3, [{ etapa: 'en_ruta', toneladas_cargadas: null }]);
  assert.equal(r.enviadas, 30);
  assert.equal(r.sinPeso, 1);
  assert.equal(r.estimados, 1);
});

test('Programa E1: «Enviadas» separa toneladas pesadas en balanza de las previstas', () => {
  const previsto = { etapa: 'en_ruta', tramo: 1, toneladas_cargadas: 29, toneladas_declaradas: null, ticket_balanza: null, peso_bruto_kg: null };
  const d = resumenDespacho(58, 2, [pesado(28.9), previsto]);
  assert.equal(d.enviadas, 57.9);
  assert.equal(d.tnPesadas, 28.9);
  assert.equal(d.tnEstimadas, 29);
  assert.equal(d.estimados, 1);
});

// Programa E3 (A8): con transbordo previsto, la llegada del tramo 1 a El Alto no es «entregado».
test('transbordo previsto sin camiones del tramo 2: el tramo 1 en El Alto no cuenta como entregado', () => {
  const r = resumenDespacho(29, 1, [pesado(29, 'entregado', 1)], 2);
  assert.equal(r.enviadas, 29);
  assert.equal(r.entregadas, 0);
  assert.equal(r.enCamino, 29);
  assert.equal(r.conTransbordo, true);
});
test('sin transbordo previsto, el tramo 1 entregado sí es entregado', () => {
  const r = resumenDespacho(29, 1, [pesado(29, 'entregado', 1)]);
  assert.equal(r.entregadas, 29);
});
test('transbordo previsto y tramo 2 entregado: cuenta lo declarado del último tramo', () => {
  const r = resumenDespacho(29, 1, [pesado(29, 'entregado', 1), { ...pesado(0, 'entregado', 2), toneladas_cargadas: null, toneladas_declaradas: 28.5 }], 2);
  assert.equal(r.entregadas, 28.5);
});

test('tolerancia del pedido: con 10 % del contrato, 95 t de 100 t no queda vencido; con 3 % general, sí', () => {
  const env = [envio(1, 100, '2026-11-20', '2026-11-25', [pesado(29, 'entregado'), pesado(29, 'entregado'), pesado(29, 'entregado'), pesado(8, 'entregado')], 4, 'pendiente')];
  const con10 = calcularPedido(pedido({ toneladas: 100, tolerancia_pct: 10, entrega_hasta: '2026-11-30', envios: env }), HOY);
  const general = calcularPedido(pedido({ toneladas: 100, entrega_hasta: '2026-11-30', envios: env }), HOY);
  assert.equal(con10.saldo, 5);
  assert.ok(!con10.riesgos.some((r) => r.startsWith('Fecha límite vencida')));
  assert.ok(general.riesgos.some((r) => r.startsWith('Fecha límite vencida')));
});
