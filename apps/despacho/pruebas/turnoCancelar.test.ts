import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ofreceCancelar, quienEnvaso, terminoSinCerrar, type CancelarVer, type QuienRegistro } from '../src/lib/turnoCancelar.ts';

const F = '2027-01-05';
const reg = (o: Partial<QuienRegistro>): QuienRegistro => ({ evento_id: 'e', turno_id: 't', tipo: 'envasado', anulado: false, usuario: 'Ana', registrado_en: `${F}T20:45:00Z`, fuera_de_horario: false, ...o });
const ver = (o: Partial<CancelarVer> = {}): CancelarVer => ({ autorizado: true, impide: null, abierto_por: 'Ana', abierto_en: `${F}T13:00:00Z`, registros: [], ...o });

test('quién cargó el envasado: un usuario, varios, y nada si está anulado o es otro registro', () => {
  assert.deepEqual(quienEnvaso([reg({})], F), { texto: 'Envasado cargado por Ana, 16:45', fuera: false });
  assert.deepEqual(quienEnvaso([reg({ registrado_en: `${F}T20:47:00Z`, fuera_de_horario: true }), reg({})], F), { texto: 'Envasado cargado por Ana, 16:45 a 16:47', fuera: true });
  assert.equal(quienEnvaso([reg({}), reg({ usuario: 'Beto', registrado_en: `${F}T20:50:00Z` })], F)?.texto, 'Envasado cargado por Ana y Beto, 16:45 a 16:50');
  assert.equal(quienEnvaso([reg({ usuario: null })], F)?.texto, 'Envasado cargado por un usuario sin nombre, 16:45');
  assert.equal(quienEnvaso([reg({ anulado: true, fuera_de_horario: true }), reg({ tipo: 'merma' })], F), null);
});

test('«Cancelar turno» se ofrece en el abierto; en el cerrado solo si nada lo impide; nunca sin permiso ni aprobado', () => {
  assert.equal(ofreceCancelar('abierto', ver()), true);
  assert.equal(ofreceCancelar('abierto', ver({ impide: 'El turno tiene 1 registro' })), true);
  assert.equal(ofreceCancelar('cerrado', ver()), true);
  assert.equal(ofreceCancelar('cerrado', ver({ impide: 'El turno tiene 1 registro' })), false);
  assert.equal(ofreceCancelar('aprobado', ver()), false);
  assert.equal(ofreceCancelar('abierto', ver({ autorizado: false })), false);
  assert.equal(ofreceCancelar('abierto', null), false);
});

test('turno que terminó sin cerrar: la hora mientras admite registros; después del plazo, null', () => {
  const t = { estado: 'abierto' as const, fecha: F, turno: null, hora_inicio: '03:00', hora_fin: '11:00', plazo_h: 24 };
  const a = (h: string) => Date.parse(`${h}Z`);
  assert.equal(terminoSinCerrar(t as never, 'abierto', a('2027-01-05T13:00:00')), null);
  assert.equal(terminoSinCerrar(t as never, 'vencido', a('2027-01-05T20:45:00')), '11:00');
  assert.equal(terminoSinCerrar(t as never, 'vencido', a('2027-01-06T16:00:00')), null);
});
