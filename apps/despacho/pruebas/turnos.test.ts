import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerLecturas, mensajePin, resumenEventos, textoEvento, turnoOlvidado } from '../src/lib/turnos.ts';

const form = (o: Record<string, string>) => { const f = new FormData(); for (const [k, v] of Object.entries(o)) f.append(k, v); return f; };

test('lecturas con punto de miles y coma decimal', () => {
  const { lecturas, error } = leerLecturas(form({ lectura_a: '48.210', lectura_b: '12904,5', otro: 'x' }));
  assert.equal(error, undefined);
  assert.deepEqual(lecturas, [{ equipo_id: 'a', lectura: 48210 }, { equipo_id: 'b', lectura: 12904.5 }]);
});

test('lectura vacía o inválida marca el campo', () => {
  assert.deepEqual(leerLecturas(form({ lectura_a: '' })).error, { campo: 'lectura_a' });
  assert.deepEqual(leerLecturas(form({ lectura_a: 'abc' })).error, { campo: 'lectura_a' });
});

test('mensajes del PIN', () => {
  assert.equal(mensajePin({ estado: 'ok' }), null);
  assert.match(mensajePin({ estado: 'pin_incorrecto', restantes: 1 })!, /Le queda 1 intento/);
  assert.match(mensajePin({ estado: 'pin_incorrecto', restantes: 3 })!, /Le quedan 3 intentos/);
  assert.match(mensajePin({ estado: 'bloqueado', hasta: '2027-01-05T14:20:00Z' })!, /hasta las 10:20/);
  assert.match(mensajePin({ estado: 'jefe_inactivo' })!, /no está activo/);
});


test('resumen sin anulados, mermas estimadas aparte', () => {
  const r = resumenEventos([
    { tipo: 'consumo', kg: 6000, clase: 'materia_prima', minutos: null, estimada: false, anulado_en: null },
    { tipo: 'consumo', kg: 60000, clase: 'materia_prima', minutos: null, estimada: false, anulado_en: '2027-01-05T10:00:00Z' },
    { tipo: 'consumo', kg: 500, clase: 'aditivo', minutos: null, estimada: false, anulado_en: null },
    { tipo: 'merma', kg: 38, clase: null, minutos: null, estimada: false, anulado_en: null },
    { tipo: 'merma', kg: 12, clase: null, minutos: null, estimada: true, anulado_en: null },
    { tipo: 'parada', kg: null, clase: null, minutos: 25, estimada: false, anulado_en: null },
    { tipo: 'parada', kg: null, clase: null, minutos: 15, estimada: false, anulado_en: null },
  ]);
  assert.deepEqual(r, { soyaKg: 6000, aditivosKg: 500, subproductoKg: 0, envasadoKg: 0, envasadoUnidades: 0, transferidoKg: 0, mermaKg: 38, mermaEstimadaKg: 12, paradaMin: 40, paradas: 2, eventos: 6, anulados: 1 });
});

test('turno olvidado: 2 horas después de su fin', () => {
  const t = { estado: 'abierto' as const, fecha: '2027-01-05', turno: { nombre: 'Mañana', hora_inicio: '06:00:00', hora_fin: '14:00:00' } };
  // Fin 14:00 La Paz = 18:00 UTC; +2 h = 20:00 UTC.
  assert.equal(turnoOlvidado(t, new Date('2027-01-05T19:59:00Z')), false);
  assert.equal(turnoOlvidado(t, new Date('2027-01-05T20:01:00Z')), true);
  const noche = { ...t, turno: { nombre: 'Noche', hora_inicio: '22:00:00', hora_fin: '06:00:00' } };
  // Fin 06:00 del día siguiente = 10:00 UTC del 6; +2 h = 12:00 UTC.
  assert.equal(turnoOlvidado(noche, new Date('2027-01-06T11:00:00Z')), false);
  assert.equal(turnoOlvidado(noche, new Date('2027-01-06T12:30:00Z')), true);
  assert.equal(turnoOlvidado({ ...t, estado: 'cerrado' }, new Date('2027-01-09T00:00:00Z')), false);
});

test('resumen y texto del envasado y la transferencia (F2c)', () => {
  const base = { clase: null, minutos: null, estimada: false, anulado_en: null };
  const r = resumenEventos([
    { ...base, tipo: 'envasado', kg: 6000, unidades: 120 },
    { ...base, tipo: 'envasado', kg: 3500.5, unidades: null },
    { ...base, tipo: 'envasado', kg: 2000, unidades: 40, anulado_en: '2027-01-05T10:00:00Z' },
    { ...base, tipo: 'transferencia', kg: 1850, clase: 'subproducto' },
  ]);
  assert.equal(r.envasadoKg, 9500.5);
  assert.equal(r.envasadoUnidades, 120);
  assert.equal(r.transferidoKg, 1850);
  assert.equal(r.anulados, 1);
  const ev = {
    id: 'e', turno_id: 't', tipo: 'envasado' as const, kg: 6000, clase: null, minutos: null, valor: null, estimada: false, nota: null,
    detalle: [{ lote_id: 'l', codigo: 'SG-0501-01', kg: 6000, producto: 'Soya en grano C-1' }],
    registrado_en: '', anulado_en: null, motivo_anulacion: null, unidades: 120, presentacion: 'saco_50' as const,
  };
  assert.deepEqual(textoEvento(ev), { titulo: 'Envasado · 120 sacos de 50 kg', detalle: 'Soya en grano C-1 · lote SG-0501-01' });
  assert.equal(textoEvento({ ...ev, presentacion: 'granel', unidades: null, kg: 3500 }).titulo, 'Envasado · 3.500 kg a granel');
  assert.equal(textoEvento({ ...ev, presentacion: 'big_bag_1200', unidades: 1 }).titulo, 'Envasado · 1 big bag');
});
