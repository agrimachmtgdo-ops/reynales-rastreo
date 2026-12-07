import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  finTexto, haceTexto, horaConDia, leerLecturas, limpiarNumero, mensajePin, resumenEventos, textoEvento, turnoAdmiteEventos, turnoOlvidado, unidadesTexto, vencimientoTurno,
} from '../src/lib/turnos.ts';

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
  assert.deepEqual(r, { soyaKg: 6000, aditivosKg: 500, subproductoKg: 0, envasadoKg: 0, envasadoUnidades: 0, sacos: 0, bigBags: 0, transferidoKg: 0, mermaKg: 38, mermaEstimadaKg: 12, paradaMin: 40, paradas: 2, eventos: 6, anulados: 1 });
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

test('T0: coma seguida de 3 cifras es separador de miles en la lectura', () => {
  const { lecturas } = leerLecturas(form({ lectura_a: '48,210', lectura_b: '48,2', lectura_c: '1.048,210' }));
  assert.deepEqual(lecturas.map((l) => l.lectura), [48210, 48.2, 1048.21]);
});

test('T0: aviso amarillo desde 15 min y vencido desde 2 h del fin; la reapertura da 2 h', () => {
  const noche = { estado: 'abierto' as const, fecha: '2026-12-03', turno: { nombre: 'Noche', hora_inicio: '22:00:00', hora_fin: '06:00:00' } };
  // Fin 06:00 del 4 en La Paz = 10:00 UTC.
  assert.equal(vencimientoTurno(noche, Date.parse('2026-12-04T10:10:00Z')).estado, 'en_hora');
  assert.equal(vencimientoTurno(noche, Date.parse('2026-12-04T10:20:00Z')).estado, 'por_cerrar');
  const v = vencimientoTurno(noche, Date.parse('2026-12-04T12:15:00Z'));
  assert.equal(v.estado, 'vencido');
  assert.equal(v.pasadoMin, 135);
  assert.equal(haceTexto(v.pasadoMin), 'hace 2 h 15 min');
  assert.equal(haceTexto(40), 'hace 40 min');
  assert.equal(finTexto(v.fin!, noche.fecha), '06:00 del viernes 4');
  assert.equal(vencimientoTurno({ ...noche, reabierto_en: '2026-12-04T15:00:00Z' }, Date.parse('2026-12-04T16:00:00Z')).estado, 'en_hora');
  assert.equal(turnoAdmiteEventos({ ...noche, cerrado_en: null }, Date.parse('2026-12-04T12:15:00Z')), false);
  assert.equal(turnoAdmiteEventos({ ...noche, estado: 'cerrado', cerrado_en: '2026-12-04T10:30:00Z' }, Date.parse('2026-12-04T11:30:00Z')), true);
  // Cerrado tarde (vencido): no abre otra ventana de 2 horas.
  assert.equal(turnoAdmiteEventos({ ...noche, estado: 'cerrado', cerrado_en: '2026-12-04T12:30:00Z' }, Date.parse('2026-12-04T13:00:00Z')), false);
});

test('T0: firmas con el día cuando no es el día del turno; sacos y big bags por separado', () => {
  assert.equal(horaConDia('2026-12-04T02:04:00Z', '2026-12-03'), '22:04');
  assert.equal(horaConDia('2026-12-04T10:10:00Z', '2026-12-03'), 'vie 4 · 06:10');
  const base = { clase: null, minutos: null, estimada: false, anulado_en: null };
  const r = resumenEventos([
    { ...base, tipo: 'envasado', kg: 500, unidades: 10, presentacion: 'saco_50' },
    { ...base, tipo: 'envasado', kg: 2400, unidades: 2, presentacion: 'big_bag_1200' },
  ]);
  assert.equal(unidadesTexto(r), '10 sacos · 2 big bags');
  assert.equal(unidadesTexto({ sacos: 1, bigBags: 0 }), '1 saco');
});

test('limpiarNumero: campo numérico del registro (celular o computadora)', () => {
  assert.equal(limpiarNumero('6.000', false), '6000');
  assert.equal(limpiarNumero('6 000 kg', false), '6000');
  assert.equal(limpiarNumero('123456789', false), '1234567');
  assert.equal(limpiarNumero('12,5', true), '12,5');
  assert.equal(limpiarNumero('12.5', true), '12,5');
  assert.equal(limpiarNumero('12,55', true), '12,5');
  assert.equal(limpiarNumero(',5', true), '0,5');
  assert.equal(limpiarNumero('8,', true), '8,');
  assert.equal(limpiarNumero('abc', true), '');
});
