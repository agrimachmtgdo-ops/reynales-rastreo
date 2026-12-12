import { test } from 'node:test';
import assert from 'node:assert/strict';
import { firmanteComprador, lineaFirmante } from '../src/lib/contratoArchivo.ts';

const enviado = (contacto: string, cargo?: string) => ({ tipo: 'enviado', detalle: { contacto, telefono: '591700', ...(cargo ? { cargo } : {}) } });

test('E2 · sin firma ni envío no hay firmante: queda la línea en blanco', () => {
  assert.equal(firmanteComprador({}, [{ tipo: 'generado', detalle: {} }]), null);
});

test('E2 · antes de firmar, el contacto del último enlace enviado con su cargo', () => {
  const f = firmanteComprador({}, [enviado('Beto Compras', 'Compras'), enviado('Ana Gerente', 'Gerente general')]);
  assert.deepEqual(f, { nombre: 'Ana Gerente', cargo: 'Gerente general' });
  assert.equal(lineaFirmante(f!), 'Ana Gerente · GERENTE GENERAL · EL COMPRADOR');
});

test('E2 · envío registrado antes de E2 (sin cargo)', () => {
  const f = firmanteComprador({}, [enviado('Ana Gerente')]);
  assert.deepEqual(f, { nombre: 'Ana Gerente', cargo: null });
  assert.equal(lineaFirmante(f!), 'Ana Gerente · EL COMPRADOR');
});

test('E2 · ya firmado: manda quien firmó', () => {
  const f = firmanteComprador(
    { firma_cliente_en: '2026-12-12T10:00:00Z', firma_cliente_nombre: 'Ana María Gerente', firma_cliente_cargo: 'Gerente' },
    [enviado('Ana Gerente', 'Gerente general')],
  );
  assert.deepEqual(f, { nombre: 'Ana María Gerente', cargo: 'Gerente' });
});
