import assert from 'node:assert/strict';
import { test } from 'node:test';
import { calcularPedido, type PedidoCartera } from '../src/lib/cartera.ts';
import { efectos, situaciones, type Regularizacion } from '../src/lib/regularizacion.ts';

const camion = { etapa: 'entregado', tramo: 1, toneladas_cargadas: 30, toneladas_declaradas: null, ticket_balanza: 'T', peso_bruto_kg: null };
const pedido = (extra: Partial<PedidoCartera> = {}): PedidoCartera => ({
  id: 'p', codigo: 'P-1', orden_compra: null, estado: 'en_ejecucion', incoterm: 'DAP', toneladas: 30, entrega_hasta: '2026-12-20', cliente_id: 'c', cliente: 'C', producto: 'H', destino: 'D',
  envios: [{ id: 'e', numero: 1, toneladas: 30, fecha_carga_planificada: '2026-12-10', entrega_vigente: '2026-12-12', estado: 'en_curso', camiones_necesarios: 1, camiones: [camion], tramos: 2 }], ...extra,
});

test('con transbordo el tramo 1 no es entrega; reconocida la entrega, sí', () => {
  assert.equal(calcularPedido(pedido(), '2026-12-23').entregadas, 0);
  const p = pedido(); p.envios[0]!.tramos = 1;
  assert.equal(calcularPedido(p, '2026-12-23').entregadas, 30);
});

test('la venta local reconocida cubre el pedido y le quita el riesgo de plazo', () => {
  const c = calcularPedido(pedido({ toneladas: 1.25, envios: [], venta_local: 1.25 }), '2026-12-23');
  assert.deepEqual([c.enviadas, c.entregadas, c.saldo, c.sinProgramar, c.enRiesgo], [1.25, 1.25, 0, 0, false]);
  assert.equal(calcularPedido(pedido({ toneladas: 1.25, envios: [] }), '2026-12-23').enRiesgo, true);
});

test('cuatro situaciones; sin permiso de cobranzas no aparece la de cobro', () => {
  const s = { comercial: 'cumplido', logistica: 'entregado', facturacion: 'anterior', financiera: null, factura_anterior: 'F-1' };
  assert.deepEqual(situaciones(s).map((x) => x.texto), ['Cumplido', 'Entregado', 'Facturado antes del sistema (F-1)']);
  assert.equal(situaciones({ ...s, financiera: 'vencido' }).at(-1)!.tono, 'alerta');
});

test('los efectos dicen qué cambia, qué no y la diferencia de kilos', () => {
  const r = { entrega: true, reconocido_kg: 60100, pedido_kg: 60000, notas: [], cobro_monto: 100, cobro_moneda: 'USD', factura_numero: null } as unknown as Regularizacion;
  const e = efectos(r).join(' ');
  assert.match(e, /No crea camiones ni descuenta existencias/); assert.match(e, /No suma en ningún banco/); assert.match(e, /\+100 kg/);
});
