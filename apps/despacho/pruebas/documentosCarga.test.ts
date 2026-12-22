import { test } from 'node:test';
import assert from 'node:assert/strict';
import { documentosCamion, etiquetaFaltaCarga, leerFaltaCarga, mensajePedidoAlAprobar, textoFaltaCarga } from '../src/lib/documentosCarga.ts';

test('textos: uno, los dos o ninguno', () => {
  assert.equal(etiquetaFaltaCarga(['contrato', 'anticipo']), 'Falta contrato y anticipo');
  assert.equal(textoFaltaCarga(['anticipo']), 'el anticipo');
  assert.equal(textoFaltaCarga([]), '');
});

test('lectura: con error o sin la migración no marca nada', async () => {
  const con = (data: unknown, error: unknown = null) => ({ rpc: async () => ({ data, error }) });
  assert.equal((await leerFaltaCarga(con(null, { code: 'PGRST202' }), ['a'])).size, 0);
  assert.deepEqual((await leerFaltaCarga(con([{ pedido_id: 'a', faltan: ['contrato', 'otro'] }]), ['a', 'b'])).get('a'), ['contrato']);
});

test('camión: sin las claves nuevas no falta nada', () => {
  assert.deepEqual(documentosCamion({ credito_requiere: true }), { faltan: [], autorizado: false });
  assert.deepEqual(documentosCamion({ documentos_faltan: ['anticipo'], documentos_autorizado: true }), { faltan: ['anticipo'], autorizado: true });
});

test('al aprobar: pedido generado, con pendientes solo en exportación, o el motivo si no se pudo', () => {
  assert.equal(mensajePedidoAlAprobar({ error: null, varios: false, exportacion: true, pendientes: ['contrato', 'anticipo'] }),
    ' Se generó su pedido. Antes de cargar falta el contrato firmado y el anticipo.');
  assert.equal(mensajePedidoAlAprobar({ error: null, varios: true, exportacion: false, pendientes: ['contrato'] }), ' Se generaron sus pedidos.');
  assert.match(mensajePedidoAlAprobar({ error: 'La fecha límite ya pasó.', varios: false, exportacion: true, pendientes: [] }), /no se generó: La fecha límite ya pasó\./);
});
