import { test } from 'node:test';
import assert from 'node:assert/strict';
import { digitosQueCambian, normalizarTelefonoContacto, telefonoConCodigo } from '../src/lib/telefonoContacto.ts';

test('teléfono del contacto: 8 dígitos → +591; Perú sin código → error', () => {
  assert.deepEqual(normalizarTelefonoContacto('73355232'), { ok: true, digitos: '59173355232' });
  assert.deepEqual(normalizarTelefonoContacto('+591 7335 5232'), { ok: true, digitos: '59173355232' });
  assert.deepEqual(normalizarTelefonoContacto('+51 955 120 044'), { ok: true, digitos: '51955120044' });
  assert.deepEqual(normalizarTelefonoContacto('59167601782'), { ok: true, digitos: '59167601782' });
  const peru = normalizarTelefonoContacto('955120044');
  assert.equal(peru.ok, false);
  assert.match((peru as { mensaje: string }).mensaje, /^Parece de Perú/);
  assert.equal(normalizarTelefonoContacto('1234567').ok, false);
  assert.deepEqual(normalizarTelefonoContacto(''), { ok: null });
  assert.equal(telefonoConCodigo('59173355232'), '+591 73355232');
  assert.equal(telefonoConCodigo('573001234567'), '+57 3001234567');
});

test('números casi iguales: se marcan los dígitos que cambian', () => {
  const m = digitosQueCambian([
    { contacto_id: 'maribel', telefono: '59167601782' },
    { contacto_id: 'prueba', telefono: '59167601602' },
    { contacto_id: 'saray', telefono: '59173355232' },
  ]);
  assert.deepEqual([...m.get('maribel')!].sort(), [8, 9]);
  assert.deepEqual([...m.get('prueba')!].sort(), [8, 9]);
  assert.equal(m.has('saray'), false);
});
