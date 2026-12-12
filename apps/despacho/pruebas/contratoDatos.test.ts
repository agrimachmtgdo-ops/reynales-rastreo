// E12 · El contenido del contrato lleva el bloque «datos» que emitir_contrato compara con la cotización.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';

register('./cargadorTsx.mjs', import.meta.url);
const { armarContrato, datosComparados } = await import('../src/lib/contrato.ts');
type Datos = Parameters<typeof armarContrato>[0];

/** Datos de ejemplo (no son de un cliente real). */
const exportador = {
  titular: 'Titular de ejemplo', razon_social: 'Industrias de Ejemplo', nit: '1234567019', ciudad: 'Yacuiba, Tarija', pais: 'Bolivia',
  lugar_emision: 'Yacuiba', firmante: 'Firmante de ejemplo', cargo: 'Representante legal', banco: 'Banco de ejemplo',
  documentos_entrega: 'Factura comercial y certificado de origen',
};
const linea = (orden: number, toneladas: number, neto: number) => ({
  id: `l${orden}`, orden, producto_id: `p${orden}`, presentacion: 'Bolsa de 50 kg', toneladas, tolerancia_pct: 5,
  precio_base: neto, precio_piso: null, ficha_id: null, pedido_id: null, descuentos: [],
  producto: { nombre: `Producto ${orden}`, nombre_documentos: null, partida_arancelaria: '1201900000', presentacion: 'Bolsa de 50 kg' },
  neto, subtotal: neto * toneladas, ficha: null,
});
const lineas = [linea(1, 250, 512.2), linea(2, 125.5, 480.35)];
const datos = {
  c: {
    id: 'c1', anio: 2026, numero: 143, version: 1, estado: 'aprobada', cliente_id: 'k1', incoterm: 'FCA', lugar_id: 'u1',
    despacho_desde: '2026-12-15', despacho_hasta: '2027-01-15', moneda: 'USD', terminos_pago: 'anticipado', anticipo_pct: null,
    saldo_dias: null, medio_pago: 'transferencia', seguro: 'comprador', recargo_pct_semana: null, recargo_tope_pct: null,
    validez_dias: 2, emitida_en: '2026-12-12T14:00:00Z', vence_el: '2026-12-16', aprobada_en: '2026-12-13T14:00:00Z', exportador,
    cliente: { razon_social: 'Cliente de Ejemplo', nit_ruc: '900000000', pais: 'PE', direccion: 'Calle 1, Lima' },
    lugar: { nombre: 'Planta Yacuiba', ciudad: 'Yacuiba', pais: 'BO', tipo: 'fabrica' }, puerto: null,
    carga: { nombre: 'Planta Yacuiba', ciudad: 'Yacuiba', pais: 'BO', tipo: 'fabrica' },
  },
  lineas, exportador,
  total: lineas.reduce((t, l) => t + l.subtotal, 0),
  toneladas: lineas.reduce((t, l) => t + l.toneladas, 0),
} as unknown as Datos;

test('E12 · datos comparados: Incoterm, lugar, moneda, toneladas y precio por línea, total redondeado', () => {
  assert.deepEqual(datosComparados(datos), {
    moneda: 'USD', incoterm: 'FCA', lugar_id: 'u1', toneladas: 375.5, total: 188333.93,
    lineas: [{ id: 'l1', toneladas: 250, precio: 512.2 }, { id: 'l2', toneladas: 125.5, precio: 480.35 }],
  });
});

test('E12 · armarContrato incluye el bloque «datos» con los mismos números que las cláusulas', () => {
  const k = armarContrato(datos, null);
  assert.deepEqual(k.datos, datosComparados(datos));
  const precio = k.clausulas.find((x) => x.titulo === 'Precio y valor')!.texto;
  assert.match(precio, /Valor total US\$ 188\.333,93 /);
});
