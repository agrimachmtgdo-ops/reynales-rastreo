import { test } from 'node:test';
import assert from 'node:assert/strict';
import { SEMAFORO, filasBalance, textoDiferencia, textoHumedadEntrada, textoHumedadSalida, type Balance } from '../src/lib/balance.ts';

const base: Balance = {
  linea_id: 'l', linea: 'Harina integral', codigo: 'harina', base_seca: true, tolerancia_pct: 2.5, periodo: 'turno',
  tolerancias: { turno: 2.5, dia: 1.5, semana: 1 },
  observacion_hasta: null, en_observacion: false, turnos: 1, abiertos: 0,
  entradas: { soya_kg: 10000, aditivos_kg: 0, subproducto_kg: 0, total_kg: 10000, humedad_pct: 12, humedad_origen: 'medida', humedad_medidas: 2 },
  consumos: [{ clase: 'materia_prima', codigo: 'RS-0401-02', kg: 10000, humedad_pct: 13, silo: 'C-01' }],
  mermas: [
    { etapa: 'Limpieza', orden: 3, estimada: false, kg: 300, destino: 'descarte', motivos: [{ motivo: 'Polvo', kg: 300 }] },
    { etapa: 'Molienda', orden: 4, estimada: false, kg: 100, destino: 'alimento_animal', motivos: [{ motivo: 'Quebrado', kg: 100 }] },
    { etapa: 'Envasado', orden: 8, estimada: false, kg: 200, destino: 'reproceso', motivos: [{ motivo: 'Saco roto', kg: 200 }] },
  ],
  envasado: [{ producto: 'Harina Integral', presentacion: 'saco_50', kg: 9000, unidades: 180, lotes: ['HI-0501-01'] }],
  merma_kg: 400, merma_estimada_kg: 0, envasado_kg: 9000, envasado_unidades: 180, transferido_kg: 0,
  merma_destino: { descarte_kg: 300, recuperado_kg: 100, reproceso_kg: 200 },
  humedad_salida: { pct: 7.63, origen: 'medida', ponderada: true, medidas: 3, etapa: 'Envasado', cuando: '2027-01-05T16:00:00Z' },
  agua_kg: 500, diferencia_kg: 100, diferencia_pct: 1, diferencia_ms_kg: 88, diferencia_ms_pct: 1,
  materia_seca_entrada_kg: 8800, semaforo: 'verde', rendimiento_pct: 90, rendimiento_soya_pct: 90,
  transferido_pct: null, merma_pct: 4, parada_min: 0, kwh: null, kwh_t: null, avisos: [],
};

test('mermas por destino; el reproceso se muestra pero no se resta', () => {
  const f = filasBalance(base);
  const mermas = f.filter((x) => x.clave.startsWith('m-'));
  assert.deepEqual(mermas.map((x) => x.titulo),
    ['Merma · Descarte', 'Merma · Alimento animal (recuperado)', 'Reproceso · vuelve a la línea']);
  assert.match(mermas[0]!.kg, /^− 300$/);
  assert.equal(mermas[2]!.kg, '(200)');
  assert.equal(mermas[2]!.informativa, true);
  assert.equal(mermas[2]!.ms, '—');
  assert.match(mermas[1]!.detalle, /^Molienda · Quebrado 100 kg$/);
});

test('copia anterior a T1a: mermas sin destino como antes', () => {
  const f = filasBalance({ ...base, mermas: [{ etapa: 'Limpieza', orden: 3, estimada: false, kg: 200, motivos: [{ motivo: 'Polvo', kg: 200 }] }] });
  assert.ok(f.some((x) => x.titulo === 'Mermas · Limpieza' && x.detalle === 'Polvo 200 kg'));
});

test('origen de las humedades', () => {
  assert.equal(textoHumedadEntrada(base), 'medida en la alimentación (2 medidas)');
  assert.equal(textoHumedadEntrada({ entradas: { ...base.entradas, humedad_origen: 'recepcion' } }), 'de las recepciones de los lotes');
  assert.equal(textoHumedadEntrada({ entradas: { ...base.entradas, humedad_pct: null } }), null);
  assert.equal(textoHumedadSalida(base), 'salida ponderada por kg con 3 medidas del turno');
  assert.equal(textoHumedadSalida({ humedad_salida: { ...base.humedad_salida!, origen: 'supuesta', ponderada: undefined } }), 'salida supuesta: última de la línea');
  const agua = filasBalance(base).find((x) => x.clave === 'agua')!;
  assert.match(agua.detalle, /medida en la alimentación .* ponderada por kg/);
});

test('error de datos: rojo y frase de cuánto sobra', () => {
  assert.equal(SEMAFORO.error_datos.clase, 'rojo');
  const b: Balance = { ...base, semaforo: 'error_datos', envasado_kg: 10200, merma_kg: 400 };
  assert.equal(textoDiferencia(b), `salió ${(600).toLocaleString('es-BO')} kg más de lo que entró`);
  assert.equal(textoDiferencia({ ...b, entradas: { ...base.entradas, total_kg: 0 } }), 'se envasó sin consumo registrado');
});

test('resumen del turno: el reproceso no suma como merma', async () => {
  const { resumenEventos } = await import('../src/lib/turnos.ts');
  const ev = (kg: number, destino: string) => ({ tipo: 'merma' as const, kg, clase: null, minutos: null, estimada: false, anulado_en: null, destino });
  const r = resumenEventos([ev(300, 'descarte'), ev(200, 'reproceso'), ev(100, 'alimento_animal')]);
  assert.equal(r.mermaKg, 400);
});
