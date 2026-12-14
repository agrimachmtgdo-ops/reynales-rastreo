import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  avisoParadaApertura, avisoRangoHumedad, avisoRegistro, destinoCorto, duracionTexto, energiaVivo, estimadoVivo, horaLaPaz,
  horometroImposible, instanteHora, maxHorasHorometro, motivoDeLinea, motivosPorUso, puntosHumedad, textoApertura,
} from '../src/lib/turnoPlanta.ts';

// Turno de referencia: abierto 21:42 y cerrado 22:03 (Bolivia) del 13-dic-2026.
const abre = '2026-12-14T01:42:00Z';
const cierra = Date.parse('2026-12-14T02:03:00Z');

test('horaLaPaz: UTC−4', () => {
  assert.equal(horaLaPaz(abre), '21:42');
  assert.equal(horaLaPaz(null), '');
});

test('horómetro: máximo = tiempo desde la apertura + 30 min; 1,0 h en 21 min es imposible', () => {
  const max = maxHorasHorometro(abre, cierra);
  assert.equal(max, 0.85);
  assert.equal(horometroImposible(1.0, max), true);
  assert.equal(horometroImposible(0.7, max), false);
  assert.equal(horometroImposible(0.7, maxHorasHorometro(abre, cierra, 10)), true);
  assert.equal(horometroImposible(0.3, max), false);
  assert.equal(horometroImposible(null, max), false);
  assert.equal(maxHorasHorometro(abre, cierra, 0), 0.35);
});

test('duración y apertura fuera de horario', () => {
  assert.equal(duracionTexto(21), '21 min');
  assert.equal(duracionTexto(65), '1 h 05 min');
  assert.equal(duracionTexto(120), '2 h');
  assert.deepEqual(textoApertura({ abierto_en: abre, apertura_fuera_horario: false, inicio_horario: null, fin_horario: null }), { texto: 'Abierto a las 21:42', fuera: false });
  const f = textoApertura({ abierto_en: abre, apertura_fuera_horario: true, inicio_horario: '2026-12-13T10:00:00Z', fin_horario: '2026-12-13T18:00:00Z' });
  assert.equal(f.fuera, true);
  assert.equal(f.texto, 'Abierto a las 21:42, fuera del horario 06:00 a 14:00');
});

test('humedad: entrada y salida van a su etapa, con material y rango', () => {
  const etapas = [
    { id: 'mol', nombre: 'Molienda', humedad_entrada: true, humedad_min: null, humedad_max: null },
    { id: 'ext', nombre: 'Extrusado', humedad_salida: true, humedad_min: 5, humedad_max: 10 },
    { id: 'env', nombre: 'Envasado', humedad_salida: false },
  ];
  const p = puntosHumedad(etapas, true);
  assert.deepEqual(p.map((x) => [x.punto, x.etapa.id, x.titulo, x.material, x.min, x.max]), [
    ['entrada', 'mol', 'Entrada a extrusora', 'grano molido', 9, 14],
    ['salida', 'ext', 'Salida de extrusora', 'harina', 5, 10],
  ]);
  assert.equal(puntosHumedad([{ id: 'x', nombre: 'Limpieza' }], false).length, 0);
  assert.equal(avisoRangoHumedad(7.5, p[1]), null);
  assert.match(avisoRangoHumedad(12, p[1])!, /fuera del rango esperado para harina/);
  assert.match(avisoRangoHumedad(12, p[1])!, /5 a 10 %/);
});

test('motivos: por línea y los más usados primero', () => {
  assert.equal(motivoDeLinea({ lineas: null }, 'h'), true);
  assert.equal(motivoDeLinea({ lineas: [] }, 'h'), true);
  assert.equal(motivoDeLinea({ lineas: ['s'] }, 'h'), false);
  const m = ['a', 'b', 'c', 'd', 'e', 'f', 'g'].map((id) => ({ id }));
  const sinUso = motivosPorUso(m, {});
  assert.deepEqual(sinUso.frecuentes.map((x) => x.id), ['a', 'b', 'c', 'd', 'e']);
  assert.deepEqual(sinUso.resto.map((x) => x.id), ['f', 'g']);
  const conUso = motivosPorUso(m, { g: 9, c: 3, f: 3 }, 4);
  assert.deepEqual(conUso.frecuentes.map((x) => x.id), ['g', 'c', 'f', 'a']);
  assert.deepEqual(conUso.resto.map((x) => x.id), ['b', 'd', 'e']);
});

test('merma: texto corto del destino', () => {
  assert.equal(destinoCorto('descarte', 'DES-01'), 'Cuenta como pérdida · entra a DES-01');
  assert.equal(destinoCorto('aprovechado', 'HIS-01'), 'Se aprovecha en HIS-01');
  assert.equal(destinoCorto('reproceso', null), 'Se reprocesa: no es pérdida');
});

test('parada antes de la apertura: se recorta o se rechaza', () => {
  const ahora = Date.parse('2026-12-14T02:00:00Z'); // 22:00
  assert.equal(instanteHora('21:30', ahora), Date.parse('2026-12-14T01:30:00Z'));
  assert.equal(instanteHora('23:10', ahora), Date.parse('2026-12-13T03:10:00Z'));
  const r = avisoParadaApertura('21:30', '21:45', abre, ahora);
  assert.equal(r.estado, 'recorta');
  assert.equal(r.minutos, 3);
  assert.match(r.texto!, /se cuenta desde las 21:42/);
  assert.equal(avisoParadaApertura('21:00', '21:20', abre, ahora).estado, 'rechaza');
  const ok = avisoParadaApertura('21:50', '21:58', abre, ahora);
  assert.deepEqual([ok.estado, ok.minutos], ['ok', 8]);
  assert.equal(avisoParadaApertura('21:30', '', abre, ahora).estado, 'recorta');
});

test('estimado y energía en vivo', () => {
  const ext = [{ capacidad_kg_h: 1000, marcha_h: 0.3, potencia_kw: 130 }, { capacidad_kg_h: 1000, marcha_h: 0.2, potencia_kw: 130 }];
  assert.equal(estimadoVivo(ext, 0.7), 350);
  assert.equal(energiaVivo(ext, 0.8), 52);
  assert.equal(estimadoVivo([{ capacidad_kg_h: 1000, marcha_h: -1 }], 1), 0);
});

test('aviso completo de lo registrado', () => {
  assert.equal(avisoRegistro({ tipo: 'merma', kg: 40, motivo: 'Barrido sucio', silo: 'DES-01', lote: 'DS-261213-01' }),
    'Merma de 40 kg (Barrido sucio) registrada en DES-01, lote DS-261213-01.');
  assert.equal(avisoRegistro({ tipo: 'merma', kg: 12.5, motivo: 'Purga de arranque o parada', etapa: 'Extrusado', destino: 'reproceso', linea: 'Harina integral' }),
    'Merma de 12,5 kg (Purga de arranque o parada, Extrusado) registrada en Harina integral: se reprocesa, no es pérdida.');
  assert.equal(avisoRegistro({ tipo: 'parada', inicio: '21:42', fin: '21:45', inicioPedido: '21:30', minutos: 3, motivo: 'Falla mecánica', equipo: 'Extrusora 1' }),
    'Parada de 21:42 a 21:45 (3 min, Falla mecánica, Extrusora 1) registrada. Empezaba a las 21:30, antes de la apertura: se cuenta desde las 21:42.');
  assert.match(avisoRegistro({ tipo: 'parada', inicio: '21:50', fin: null, motivo: 'Corte de energía' }), /desde las 21:50 \(Corte de energía\) registrada: la línea queda parada/);
  assert.equal(avisoRegistro({ tipo: 'humedad', valor: 12.5, punto: 'entrada a extrusora', etapa: 'Molienda' }), 'Humedad de 12,5 % (entrada a extrusora, Molienda) registrada.');
  assert.equal(avisoRegistro({ tipo: 'consumo', clase: 'aditivo', kg: 25, silo: 'AD-01', lote: 'AD-1' }), 'Aditivo de 25 kg registrado del silo AD-01, lote AD-1.');
  assert.equal(avisoRegistro({ tipo: 'nota' }), 'Nota registrada.');
});
