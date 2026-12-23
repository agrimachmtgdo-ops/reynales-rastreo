import assert from 'node:assert/strict';
import { test } from 'node:test';
import { porPlanta, totalPlantas, type Saldo } from '../src/lib/consolidado.ts';

const s = (unidad: string, rubro: string, moneda: 'BOB' | 'USD', importe: number | string): Saldo =>
  ({ unidad_id: unidad === 'Sin planta' ? null : unidad, unidad, rubro, lado: 'activo', moneda, importe, titulares: 1 });
const DATOS = [
  s('A', 'caja', 'BOB', '100.10'), s('A', 'bancos', 'BOB', '200.20'), s('A', 'bancos', 'USD', 50), s('A', 'cheques', 'BOB', 999), s('A', 'por_cobrar', 'USD', 70),
  s('A', 'por_pagar', 'BOB', 300), s('A', 'anticipos_proveedores', 'BOB', 120), s('B', 'bancos', 'BOB', 10), s('Sin planta', 'por_cobrar', 'USD', 5),
];

test('el disponible suma cajas y bancos por moneda, sin cheques', () => {
  const b = porPlanta(DATOS)[0]!.bloques.find((x) => x.clave === 'disponible')!;
  assert.deepEqual(b.subtotal, { titulo: 'Total disponible', BOB: 300.3, USD: 50 });
  assert.deepEqual(porPlanta(DATOS)[0]!.bloques.find((x) => x.clave === 'cheques')!.filas, [{ rubro: 'cheques', BOB: 999, USD: null }]);
});

test('la deuda y los anticipos quedan en bloques distintos, sin restarse', () => {
  const a = porPlanta(DATOS)[0]!.bloques;
  assert.equal(a.find((x) => x.clave === 'pagar')!.filas[0]!.BOB, 300);
  assert.equal(a.find((x) => x.clave === 'anticipos')!.filas[0]!.BOB, 120);
  assert.equal(a.find((x) => x.clave === 'anticipos')!.subtotal, null);
});

test('una moneda sin movimientos queda vacía, no en cero', () => {
  assert.equal(porPlanta(DATOS)[1]!.bloques[0]!.filas[0]!.USD, null);
});

test('lo que no tiene planta tiene su propio grupo y entra en el total general', () => {
  assert.deepEqual(porPlanta(DATOS).map((p) => p.unidad), ['A', 'B', 'Sin planta']);
  assert.equal(totalPlantas(DATOS).find((x) => x.clave === 'cobrar')!.filas[0]!.USD, 75);
  assert.equal(totalPlantas(DATOS).find((x) => x.clave === 'disponible')!.subtotal!.BOB, 310.3);
});
