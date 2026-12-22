import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { consolidarPaquetes, porPlanta, textoCentavos, type Paquete, type Saldo } from '../src/lib/consolidado.ts';

const paquete = (unidad: string, importes: [string, string, string][], corte = '2028-04-30'): Paquete => {
  const cuerpo = { esquema: 1, empresa: 'Prueba', corte, aperturas: [], pendientes: 0,
    saldos: importes.map(([rubro, moneda, importe]) => ({ unidad, rubro, lado: 'pasivo', moneda, importe })) };
  const texto = JSON.stringify(cuerpo);
  return { ...cuerpo, texto, huella: createHash('sha256').update(texto, 'utf8').digest('hex') };
};

test('cada planta tiene su tabla y cada moneda su columna; sin dato no es cero', () => {
  const s = (unidad: string, rubro: string, moneda: 'BOB' | 'USD', importe: number): Saldo => ({ unidad_id: null, unidad, rubro, lado: 'activo', moneda, importe, titulares: 1 });
  const g = porPlanta([s('A', 'por_cobrar', 'USD', 5), s('A', 'caja', 'BOB', 3), s('A', 'por_cobrar', 'BOB', 7), s('B', 'caja', 'BOB', 1)]);
  assert.deepEqual(g.map((x) => x.unidad), ['A', 'B']);
  assert.deepEqual(g[0]!.filas, [{ rubro: 'caja', lado: 'activo', BOB: 3, USD: null }, { rubro: 'por_cobrar', lado: 'activo', BOB: 7, USD: 5 }]);
});

test('dos plantas se suman por rubro y moneda, sin mezclar monedas ni perder centavos', () => {
  const t = consolidarPaquetes([paquete('A', [['por_pagar', 'BOB', '0.10'], ['productores', 'USD', '100']]), paquete('B', [['por_pagar', 'BOB', '0.20'], ['por_pagar', 'USD', '7.5']])]);
  assert.deepEqual(t.map((x) => [x.rubro, x.moneda, x.centavos]), [['por_pagar', 'BOB', 30n], ['por_pagar', 'USD', 750n], ['productores', 'USD', 10000n]]);
});

test('una planta repetida, un archivo tocado, otro corte o un saldo sin planta detienen la consolidación', () => {
  const a = paquete('A', [['por_pagar', 'BOB', '1']]);
  assert.throws(() => consolidarPaquetes([a, a]), /dos paquetes/);
  assert.throws(() => consolidarPaquetes([{ ...a, texto: a.texto.replace('"1"', '"2"') }]), /modificado/);
  assert.throws(() => consolidarPaquetes([a, paquete('B', [], '2028-03-31')]), /corte distintas/);
  assert.throws(() => consolidarPaquetes([paquete('Sin planta', [['por_pagar', 'BOB', '1']])]), /sin planta/);
});

test('los centavos se escriben con punto de miles y coma decimal', () => {
  assert.deepEqual([0n, 5n, 123456n, -100000000n].map(textoCentavos), ['0,00', '0,05', '1.234,56', '-1.000.000,00']);
});
