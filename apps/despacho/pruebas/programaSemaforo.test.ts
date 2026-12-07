import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';

// programa.ts importa './pedidos' y './tarifas' sin extensión (estilo Next): se resuelve agregando «.ts».
register('data:text/javascript,' + encodeURIComponent(`
export async function resolve(especificador, contexto, siguiente) {
  try { return await siguiente(especificador, contexto); }
  catch (e) {
    if (especificador.startsWith('.') && !especificador.endsWith('.ts')) return siguiente(especificador + '.ts', contexto);
    throw e;
  }
}`));
const { camionesCubiertos, semaforo, semaforoTramo2, textoWhatsApp } = await import('../src/lib/programa.ts');
type Fila = Parameters<typeof semaforo>[0];

const HOY = '2027-02-05';
const fila = (p: Partial<Fila> = {}): Fila => ({
  envio_id: 'e', numero: 1, estado: 'pendiente', toneladas: 58, fecha_carga: '2027-02-06', entrega_vigente: '2027-02-10',
  entrega_comprometida: '2027-02-10', presentacion: '2027-02-06T11:00:00Z', embarque_fecha: null, pedido_id: 'p', pedido_codigo: 'PED-1',
  orden_compra: null, producto: 'Harina', incoterm: 'CPT', cliente: 'Cliente', destino: 'Desaguadero', destino_pais: 'PE',
  camiones_necesarios: 2, camiones_pedidos: 2, camiones_confirmados: 2, camiones_asignados: 0, camiones_en_fabrica: 0, camiones_ausentes: 0,
  mision_id: null, mision_codigo: null, mision_etapa: null, costo: null, ...p,
});

test('E2 · camión que no se presentó: deja de contar y el envío pasa a rojo', () => {
  const f = fila({ camiones_asignados: 1, camiones_ausentes: 1 });
  assert.equal(camionesCubiertos(f), 1);
  assert.equal(semaforo(f, HOY, 4), 'rojo');
});

test('E2 · con un camión de reemplazo el envío vuelve a «Camiones completos»', () => {
  const f = fila({ camiones_asignados: 2, camiones_ausentes: 1 });
  assert.equal(camionesCubiertos(f), 2);
  assert.equal(semaforo(f, HOY, 4), 'listo');
});

test('E2 · confirmados sin placa todavía cuentan', () => {
  assert.equal(camionesCubiertos(fila({ camiones_asignados: 0 })), 2);
});

test('E2 · tramo El Alto: sin transbordo no hay semáforo; sin camiones a 1 día de la carga, rojo', () => {
  assert.equal(semaforoTramo2(fila(), HOY), null);
  assert.equal(semaforoTramo2(fila({ transbordo: true, t2_pedidos: 0, t2_confirmados: 0 }), HOY), 'rojo');
  assert.equal(semaforoTramo2(fila({ transbordo: true, fecha_carga: '2027-02-12', t2_pedidos: 0 }), HOY), 'amarillo');
  assert.equal(semaforoTramo2(fila({ transbordo: true, t2_confirmados: 2 }), HOY), 'listo');
  assert.equal(semaforoTramo2(fila({ transbordo: true, estado: 'en_curso', fecha_carga: '2027-02-01', t2_confirmados: 1 }), HOY), 'rojo');
});

test('E2 · el WhatsApp del tramo 1 usa la fecha de la presentación (víspera)', () => {
  const t = textoWhatsApp(fila({ presentacion: '2027-02-05T22:00:00Z' }), { camiones_pedidos: 2, presentacion: null, tarifa: null, tarifa_tipo: 'viaje', moneda: 'BOB' }, 'Fábrica');
  assert.match(t, /presentarse el 05\/02\/2027 18:00/);
});

// Programa E4 (M7): una sola escala de estados, con el riesgo aparte.
test('escala única del envío: de planificado a entregado', async () => {
  const { etapaEnvio, nombreEtapa, riesgoDe } = await import('../src/lib/programa.ts');
  const base = { estado: 'pendiente', camiones_pedidos: 0, camiones_confirmados: 0, camiones_asignados: 0, camiones_ausentes: 0, camiones_necesarios: 2 };
  assert.equal(etapaEnvio({ ...base, estado: 'planificado' }), 'planificado');
  assert.equal(etapaEnvio(base), 'confirmado');
  assert.equal(etapaEnvio({ ...base, camiones_pedidos: 2, camiones_confirmados: 1 }), 'pedidos');
  assert.equal(etapaEnvio({ ...base, camiones_pedidos: 2, camiones_confirmados: 2 }), 'completos');
  assert.equal(etapaEnvio({ ...base, camiones_pedidos: 2, camiones_confirmados: 2, camiones_asignados: 1, camiones_ausentes: 1 }), 'pedidos',
    'un camión que no se presentó deja el envío en «Camiones pedidos»');
  assert.equal(etapaEnvio({ ...base, estado: 'en_curso' }), 'en_camino');
  assert.equal(etapaEnvio({ ...base, estado: 'cumplido' }), 'entregado');
  assert.equal(nombreEtapa('completos'), '4 Camiones completos');
  assert.equal(riesgoDe('rojo'), 'alto');
  assert.equal(riesgoDe('amarillo'), 'atencion');
  assert.equal(riesgoDe('listo'), null);
  assert.equal(riesgoDe('a_tiempo', true), 'alto');
});
