import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerAnticipos, leerUnificados, montoSugerido, resumenAnticipos, textoAprobacionesAnticipo } from '../src/lib/anticipos.ts';

const fila = (x: Record<string, unknown>) => ({
  anticipo_id: 'a', numero: 'ANP-2027-0001', tercero_id: 't', tercero: 'Sacos', finalidad: 'Sacos', entrega_esperada: null, fecha: '2027-01-05',
  moneda: 'BOB', monto: '40000', aplicado: '0', devuelto: '0', saldo: '40000', estado: 'entregado', dias_atraso: null, cuenta: 'Banco',
  medio: 'transferencia', centro: null, aprobaciones_requeridas: 2, aprobaciones: 2, requiere_propietario: false, ya_aprobe: false,
  puedo_aprobar: false, registrado_por: null, libro_numero: null, libro_estado: null, motivo_cierre: null, ...x,
});

test('leer anticipos: números desde texto', () => {
  const [a] = leerAnticipos([fila({ dias_atraso: '3' })]);
  assert.equal(a!.monto, 40000);
  assert.equal(a!.dias_atraso, 3);
  assert.equal(leerAnticipos([fila({})])[0]!.dias_atraso, null);
});

test('resumen: entregados de todos los orígenes, atrasado solo con saldo, recibidos y por aprobar', () => {
  const unificados = leerUnificados([
    { origen: 'cxp', sentido: 'entregado', tercero: 'Sacos', moneda: 'BOB', saldo: '40000', detalle: '', ruta: null },
    { origen: 'estiba', sentido: 'entregado', tercero: 'Cuadrilla', moneda: 'BOB', saldo: '35000', detalle: '', ruta: null },
    { origen: 'acopio', sentido: 'entregado', tercero: 'Sacos', moneda: 'BOB', saldo: '20000', detalle: '', ruta: null },
    { origen: 'cobranzas', sentido: 'recibido', tercero: 'Molinos', moneda: 'USD', saldo: '15000', detalle: '', ruta: null },
  ]);
  const propios = leerAnticipos([
    fila({ dias_atraso: 12, saldo: '20000' }),
    fila({ anticipo_id: 'b', dias_atraso: 2, saldo: '0' }),
    fila({ anticipo_id: 'c', estado: 'por_aprobar', saldo: '0' }),
  ]);
  const r = resumenAnticipos(unificados, propios);
  assert.deepEqual(r.entregados, [{ moneda: 'BOB', saldo: 95000, anticipos: 3, terceros: 2 }]);
  assert.deepEqual(r.atrasado, [{ moneda: 'BOB', saldo: 20000, anticipos: 1 }]);
  assert.deepEqual(r.recibidos, [{ moneda: 'USD', saldo: 15000, clientes: 1 }]);
  assert.equal(r.porAprobar, 1);
});

test('texto de aprobaciones y monto sugerido', () => {
  assert.equal(textoAprobacionesAnticipo({ aprobaciones: 1, aprobaciones_requeridas: 2, requiere_propietario: false }), '1 de 2 aprobaciones');
  assert.equal(textoAprobacionesAnticipo({ aprobaciones: 0, aprobaciones_requeridas: 2, requiere_propietario: true }), '0 de 2 aprobaciones · una del propietario');
  assert.equal(montoSugerido(40000, 25000), 25000);
  assert.equal(montoSugerido(15000, 100000), 15000);
  assert.equal(montoSugerido(-1, 10), 0);
});
