import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cifrasRendimiento, detalleOrigen, filasBalance, type Balance } from '../src/lib/balance.ts';
import { textoSemana } from '../src/lib/balanceOficial.ts';
import { leerEnProceso } from '../src/lib/turnos.ts';

const base: Balance = {
  linea_id: 'l', linea: 'Harina integral', codigo: 'harina', base_seca: false, tolerancia_pct: 1.5, periodo: 'dia',
  observacion_hasta: null, en_observacion: false, turnos: 2, abiertos: 0,
  entradas: { soya_kg: 10000, aditivos_kg: 0, subproducto_kg: 0, total_kg: 10000, humedad_pct: null },
  consumos: [{ clase: 'materia_prima', codigo: 'RS-1', kg: 10000, humedad_pct: null, silo: 'C-01' }],
  mermas: [],
  envasado: [
    { producto: 'Harina', presentacion: 'saco_50', kg: 5040, kg_registrado: 5000, unidades: 100, lotes: ['HY-1'], origen: 'estimado', muestra_kg: 50.4 },
    { producto: 'Harina', presentacion: 'big_bag_1200', kg: 2390, kg_registrado: 2390, unidades: 2, lotes: ['HY-2'], origen: 'pesado' },
    { producto: 'Harina', presentacion: 'saco_40', kg: 400, kg_registrado: 400, unidades: 10, lotes: ['HY-3'], origen: 'nominal' },
  ],
  merma_kg: 0, merma_estimada_kg: 0, envasado_kg: 7830, envasado_unidades: 112, transferido_kg: 0,
  humedad_salida: null, agua_kg: 0, diferencia_kg: 2470, diferencia_pct: 24.5, diferencia_ms_kg: null, diferencia_ms_pct: null,
  materia_seca_entrada_kg: null, semaforo: 'rojo', rendimiento_pct: 78, rendimiento_soya_pct: 78, transferido_pct: null,
  merma_pct: 0, parada_min: 0, kwh: null, kwh_t: null, avisos: [],
  proceso: { inicio_kg: 300, fin_kg: 200, inicio_registrado: false, fin_registrado: true, disponible_kg: 10100 },
  rendimiento: { ms_pct: null, ms_salida_kg: null, ms_entrada_kg: null, kg_t: 743, envasado_t: 7.4, soya_t: 10, teorico_kg_t: 950, teorico_pct: 78.2 },
};

test('en proceso al inicio suma y al final resta, ambos estimados', () => {
  const f = filasBalance(base);
  const ini = f.find((x) => x.clave === 'p-ini')!;
  const fin = f.find((x) => x.clave === 'p-fin')!;
  assert.equal(ini.kg, '+ 300');
  assert.equal(ini.medicion, 'Estimado');
  assert.match(ini.detalle, /turno anterior/);
  assert.match(fin.kg, /^− 200$/);
  // Orden: inicio después del total de entradas; final antes del envasado.
  const claves = f.map((x) => x.clave);
  assert.ok(claves.indexOf('p-ini') === claves.indexOf('e-total') + 1);
  assert.ok(claves.indexOf('p-fin') < claves.findIndex((c) => c.startsWith('s-')));
});

test('sin producto en proceso no hay filas de proceso (copias anteriores a T1b)', () => {
  const { proceso: _p, ...sin } = base;
  const f = filasBalance(sin as Balance);
  assert.ok(!f.some((x) => x.clave.startsWith('p-')));
});

test('envasado: medición según el origen del peso', () => {
  const s = filasBalance(base).filter((x) => x.clave.startsWith('s-'));
  assert.deepEqual(s.map((x) => x.medicion), ['Estimado', 'Pesado', 'Nominal']);
  assert.match(s[0]!.detalle, /muestra de 5 sacos: 50,4 kg por saco/);
  assert.equal(s[2]!.aviso, true);
  assert.match(s[2]!.detalle, /falta la muestra de 5 sacos/);
  assert.equal(detalleOrigen({ origen: 'nominal', presentacion: 'big_bag_1200', muestra_kg: null, kg: 1200 }), 'peso nominal: sin peso de balanza');
});

test('rendimiento en tres cifras', () => {
  const c = cifrasRendimiento(base)!;
  assert.deepEqual(c.map((x) => x.clave), ['ms', 'kgt', 'teo']);
  assert.equal(c[1]!.valor, '743 kg/t');
  assert.match(c[1]!.detalle, /7,4 t de 10,0 t/);
  assert.match(c[2]!.valor, /78,2 %/);
  assert.equal(c[2]!.detalle, 'Teórico 950 kg/t');
  assert.equal(c[0]!.detalle, 'Falta la humedad');
  assert.equal(cifrasRendimiento({ rendimiento: undefined }), null);
});

test('kg en proceso: miles con punto, coma decimal, vacíos fuera y rango', () => {
  const f = new FormData();
  f.set('proceso_a', '1.200'); f.set('proceso_b', '35,5'); f.set('proceso_c', ''); f.set('otro', '9');
  assert.deepEqual(leerEnProceso(f), { items: [{ etapa_id: 'a', kg: 1200 }, { etapa_id: 'b', kg: 35.5 }], anotado: true });
  const vacio = new FormData(); vacio.set('proceso_a', ' ');
  assert.equal(leerEnProceso(vacio).anotado, false);
  const malo = new FormData(); malo.set('proceso_a', '200000');
  assert.equal(leerEnProceso(malo).error?.campo, 'proceso_a');
});

test('texto de la semana nombra el día excluido', () => {
  const dias = [
    { fecha: '2026-11-30', turnos: 2 }, { fecha: '2026-12-01', turnos: 2 }, { fecha: '2026-12-02', turnos: 2 },
    { fecha: '2026-12-03', turnos: 1 }, { fecha: '2026-12-04', turnos: 0 }, { fecha: '2026-12-05', turnos: 0 }, { fecha: '2026-12-06', turnos: 0 },
  ];
  assert.equal(textoSemana(dias, ['2026-12-03'], 0.61, 1), 'Semana hasta hoy, sin el jueves 3: 0,61 % · dentro (±1 %)');
  assert.equal(textoSemana(dias, [], -1.4, 1), 'Semana hasta hoy: -1,40 % · fuera (±1 %)');
  assert.equal(textoSemana(dias.map((d) => ({ ...d, turnos: 0 })), [], null, 1), 'Sin turnos esta semana.');
});
