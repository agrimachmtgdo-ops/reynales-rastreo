import { test } from 'node:test';
import assert from 'node:assert/strict';
import { enCorreccion, mensajePin, turnoAdmiteEventos, type TurnoPlanta } from '../src/lib/turnos.ts';

const HORA = 3_600_000;
const ahora = Date.parse('2026-12-04T15:00:00Z'); // 11:00 en La Paz
const base: Pick<TurnoPlanta, 'estado' | 'fecha' | 'turno' | 'cerrado_en'> & { correccion_hasta?: string | null } = {
  estado: 'cerrado', fecha: '2026-12-03', turno: { nombre: 'Noche', hora_inicio: '22:00:00', hora_fin: '06:00:00' },
  cerrado_en: '2026-12-04T10:02:00Z',
};

test('T2a: un turno cerrado hace horas no admite registros, salvo durante la corrección', () => {
  assert.equal(turnoAdmiteEventos(base, ahora), false);
  const corrigiendo = { ...base, correccion_hasta: new Date(ahora + HORA).toISOString() };
  assert.equal(enCorreccion(corrigiendo, ahora), true);
  assert.equal(turnoAdmiteEventos(corrigiendo, ahora), true);
  const terminada = { ...base, correccion_hasta: new Date(ahora - 60_000).toISOString() };
  assert.equal(enCorreccion(terminada, ahora), false);
  assert.equal(turnoAdmiteEventos(terminada, ahora), false);
});

test('T2a: un turno aprobado o abierto no está «en corrección»', () => {
  const hasta = new Date(ahora + HORA).toISOString();
  assert.equal(enCorreccion({ estado: 'aprobado', correccion_hasta: hasta }, ahora), false);
  assert.equal(enCorreccion({ estado: 'abierto', correccion_hasta: hasta }, ahora), false);
});

test('T2a: firma vencida pide el PIN y el bloqueo indica cómo desbloquear', () => {
  assert.match(mensajePin({ estado: 'firma_vencida' }) ?? '', /escriba su PIN/);
  assert.match(mensajePin({ estado: 'bloqueado', hasta: '2026-12-04T14:27:00Z' }) ?? '', /desbloquearlo en Catálogos/);
  assert.equal(mensajePin({ estado: 'ok', firma: 'x', vence: '2026-12-04T15:30:00Z' }), null);
});
