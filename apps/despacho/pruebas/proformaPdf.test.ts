import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
import { nombreArchivoProforma } from '../src/lib/proformaArchivo.ts';

test('nombre del PDF de la proforma: número con 3 cifras, año corto y versión desde la 2', () => {
  assert.equal(nombreArchivoProforma({ numero: 138, anio: 2026, version: 1 }), 'Proforma-138-26.pdf');
  assert.equal(nombreArchivoProforma({ numero: 7, anio: 2027, version: 2 }), 'Proforma-007-27-v2.pdf');
  assert.equal(nombreArchivoProforma({ numero: null, anio: null, version: 1 }), 'Proforma-borrador.pdf');
});

// I8 · El PDF se arma con componentes .tsx: el cargador compila JSX y traduce «@/» (ver pruebas/cargadorTsx.mjs).
register('./cargadorTsx.mjs', import.meta.url);

// Fase 0 B · la proforma toma nombre y logo de la empresa con empresa_publica (una llamada a la base). Aquí la base es
// simulada: responde los datos de ejemplo, o no responde cuando la prueba lo pide.
process.env.NEXT_PUBLIC_SUPABASE_URL = 'https://ejemplo.supabase.co';
process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY = 'clave-de-ejemplo';
let baseResponde = true;
const fetchOriginal = globalThis.fetch;
globalThis.fetch = (async (entrada: string | URL | Request, opciones?: RequestInit) => {
  const url = String(entrada instanceof Request ? entrada.url : entrada);
  if (url === 'https://ejemplo.supabase.co/rest/v1/rpc/empresa_publica') {
    if (!baseResponde) throw new TypeError('fetch failed');
    return new Response(JSON.stringify({ nombre_corto: 'Ejemplo', razon_social: 'Industrias de Ejemplo', logo_url: '/logo.png' }),
      { headers: { 'Content-Type': 'application/json' } });
  }
  return fetchOriginal(entrada, opciones);
}) as typeof fetch;

const { pdfProforma } = await import('../src/lib/pdf/ProformaPdf.tsx');
const { MarcaNoDisponible } = await import('../src/lib/pdf/marca.ts');
const { contenidoProforma, detalleMensajeProforma, textoEntregaMensaje } = await import('../src/lib/proformaContenido.ts');
type Datos = Parameters<typeof pdfProforma>[0];

/** Datos de ejemplo (no son de un cliente real): exportador, cliente y dos productos con descuento. */
const exportador = {
  titular: 'Titular de ejemplo', razon_social: 'Industrias de Ejemplo', nit: '1234567019', matricula: '1234567019',
  direccion: 'Av. Ejemplo 123', ciudad: 'Yacuiba, Tarija', pais: 'Bolivia', telefono: '+591 70000000', correo: 'ventas@ejemplo.bo',
  lugar_emision: 'Yacuiba', firmante: 'Firmante de ejemplo', cargo: 'Representante legal',
  banco: 'Banco de ejemplo', banco_direccion: 'Ciudad de Panamá, Panamá', tipo_cuenta: 'Cuenta corriente', cuenta: '0000000000',
  swift: 'XXXXPAPA', banco_intermediario: 'Banco intermediario de ejemplo', swift_intermediario: 'XXXXUS33', aba_intermediario: '000000000',
  documentos_entrega: 'Factura comercial, certificado de origen, certificado fitosanitario, lista de empaque y certificado de análisis (COA) por lote',
};

const linea = (orden: number, nombre: string, toneladas: number, precio: number, descuentos: { concepto: string; tipo: 'pct' | 'monto'; valor: number }[] = []) => {
  const neto = precio - descuentos.reduce((t, d) => t + (d.tipo === 'pct' ? (precio * d.valor) / 100 : d.valor), 0);
  return {
    id: `l${orden}`, orden, producto_id: `p${orden}`, presentacion: 'Bolsa de polipropileno de 50 kg', toneladas, tolerancia_pct: 5,
    precio_base: precio, precio_piso: null, ficha_id: null, pedido_id: null, descuentos,
    producto: { nombre, nombre_documentos: null, partida_arancelaria: '1201900000', presentacion: 'Bolsa de polipropileno de 50 kg' },
    neto, subtotal: neto * toneladas, ficha: null,
  };
};

function cotizacion(incoterm: 'CFR' | 'FCA'): Datos {
  const maritima = incoterm === 'CFR';
  const lineas = [
    linea(1, 'Soya en grano calidad C-1', 250, 520, [{ concepto: 'Humedad', tipo: 'pct', valor: 1.5 }]),
    linea(2, 'Harina integral de soya', 125.5, 480),
  ];
  const c = {
    id: 'c1', anio: 2026, numero: 143, version: 1, anterior_id: null, estado: 'enviada', cliente_id: 'k1', contacto: 'Contacto de ejemplo',
    incoterm, lugar_id: 'u1', despacho_desde: '2026-12-15', despacho_hasta: '2027-01-15', moneda: 'USD', tipo_cambio: 6.96,
    terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 30, medio_pago: 'transferencia', seguro: 'comprador',
    recargo_pct_semana: 1, recargo_tope_pct: 10, validez_dias: 2, emitida_en: '2026-12-12T14:00:00Z', vence_el: '2026-12-16',
    exportador, embarques_parciales: true, embarques_parciales_detalle: 'en contenedores de 20 pies',
    cliente: { razon_social: 'Cliente de Ejemplo S.A.S.', nit_ruc: '900000000', pais: 'CO', direccion: 'Calle 1 # 2-3, Cali' },
    lugar: maritima ? { nombre: 'Buenaventura', ciudad: 'Buenaventura', pais: 'CO', tipo: 'puerto' } : { nombre: 'Planta Yacuiba', ciudad: 'Yacuiba', pais: 'BO', tipo: 'fabrica' },
    puerto: maritima ? { nombre: 'Arica', ciudad: 'Arica', pais: 'CL', tipo: 'puerto' } : null,
    carga: maritima ? { nombre: 'Santa Cruz de la Sierra', ciudad: 'Santa Cruz', pais: 'BO', tipo: 'almacen' } : { nombre: 'Planta Yacuiba', ciudad: 'Yacuiba', pais: 'BO', tipo: 'fabrica' },
  };
  return {
    c, lineas, exportador,
    total: lineas.reduce((t, l) => t + l.subtotal, 0),
    toneladas: lineas.reduce((t, l) => t + l.toneladas, 0),
  } as unknown as Datos;
}

/** Hojas del PDF: cuenta los objetos de página («/Type /Page», no «/Pages»). */
const hojas = (pdf: Buffer) => (pdf.toString('latin1').match(/\/Type\s*\/Page(?![s\w])/g) ?? []).length;

for (const incoterm of ['CFR', 'FCA'] as const) {
  test(`I8 · la proforma ${incoterm} ocupa una sola hoja carta (sin fichas anexas)`, async () => {
    const pdf = await pdfProforma(cotizacion(incoterm));
    assert.ok(pdf.subarray(0, 5).toString() === '%PDF-', 'es un PDF');
    assert.equal(hojas(pdf), 1);
    assert.match(pdf.toString('latin1'), /\/MediaBox\s*\[\s*0 0 612 792\s*\]/, 'tamaño carta');
  });
}

test('I8 · banda de datos clave: fecha, Incoterm con puerto de embarque, validez y total', () => {
  const cfr = contenidoProforma(cotizacion('CFR'));
  assert.deepEqual(cfr.clave.map((d) => d.titulo), ['Fecha de emisión', 'Incoterms® 2020', 'Oferta válida hasta', 'Total a pagar']);
  assert.equal(cfr.clave[1]!.valor, 'CFR Buenaventura');
  assert.match(cfr.clave[1]!.detalle ?? '', /^Embarque en Arica/);
  assert.equal(cfr.clave[2]!.valor, '16/12/2026');
  assert.match(cfr.clave[3]!.valor, /^USD /);
  const titulos = (filas: { titulo: string }[][]) => filas.flat().map((d) => d.titulo);
  assert.ok(titulos(cfr.entrega).includes('Puerto de embarque'));
  assert.ok(titulos(cfr.entrega).includes('Puerto de destino'), 'CFR: el lugar es el puerto de destino');
  assert.deepEqual(titulos(cfr.banco ?? []), ['Beneficiario', 'Cuenta', 'Banco', 'Código SWIFT', 'Intermediario', 'SWIFT / ABA intermediario']);
  const fca = contenidoProforma(cotizacion('FCA'));
  assert.equal(fca.clave[1]!.detalle, null, 'FCA no muestra puerto de embarque');
  assert.ok(!titulos(fca.entrega).some((t) => t.startsWith('Puerto')));
  assert.equal(fca.numero, 'N.º 143/26');
});

test('I8 · CFR con tres productos sigue en una sola hoja', async () => {
  const datos = cotizacion('CFR');
  const extra = [linea(3, 'Soya en grano calidad C-2', 100, 505, [{ concepto: 'Impurezas', tipo: 'monto', valor: 3 }])];
  const conTres = { ...datos, lineas: [...datos.lineas, ...extra], total: datos.total + extra.reduce((t, l) => t + l.subtotal, 0), toneladas: datos.toneladas + 100 } as Datos;
  assert.equal(hojas(await pdfProforma(conTres)), 1);
});

test('O3 · validez cortada por el fin del despacho: lo dice en vez de «N días hábiles»', () => {
  const datos = cotizacion('CFR');
  const cortada = { ...datos, c: { ...datos.c, despacho_hasta: '2026-12-15', vence_el: '2026-12-15' } } as Datos;
  const p = contenidoProforma(cortada);
  assert.equal(p.validez, 'Hasta el 15/12/2026 (fin del plazo de despacho)');
  assert.equal(p.clave[2]!.detalle, 'Fin del plazo de despacho');
  const normal = contenidoProforma(datos);
  assert.equal(normal.validez, 'Hasta el 16/12/2026');
  assert.match(normal.clave[2]!.detalle ?? '', /^Despacho /);
});

test('D3 · el mensaje de WhatsApp usa el mismo texto de entrega que la proforma', () => {
  const cfr = contenidoProforma(cotizacion('CFR'));
  const regla = cfr.entrega.flat().find((d) => d.titulo === 'Incoterms® 2020')!;
  const msg = textoEntregaMensaje(cfr);
  assert.ok(msg.startsWith(`Entrega: ${regla.fuerte} (Incoterms® 2020)`));
  assert.match(msg, /Puerto de embarque: Arica, Chile/);
  assert.match(msg, /Plazo de despacho: Del 15\/12\/2026 al 15\/01\/2027\.$/);
  const fca = textoEntregaMensaje(contenidoProforma(cotizacion('FCA')));
  assert.ok(!fca.includes('Puerto de embarque'), 'FCA sin puerto de embarque');
});

test('E9 · el mensaje de WhatsApp lleva productos, toneladas, Incoterm y lugar, puerto de embarque y plazo', () => {
  const cfr = detalleMensajeProforma(contenidoProforma(cotizacion('CFR')));
  assert.equal(cfr.length, 5);
  assert.match(cfr[0]!, /^Productos: .*Soya en grano calidad C-1, 250,00 TM; .*Harina integral de soya, 125,50 TM \(total 375,50 TM\)$/);
  assert.match(cfr[1]!, /^Entrega: CFR Buenaventura.* \(Incoterms® 2020\)$/);
  assert.equal(cfr[2], 'Puerto de embarque: Arica, Chile');
  assert.equal(cfr[3], 'Plazo de despacho: Del 15/12/2026 al 15/01/2027');
  assert.match(cfr[4]!, /^Pago: 30 % de anticipo \(USD [\d.,]+\) por transferencia bancaria\. Saldo 70 % /);
  const fca = detalleMensajeProforma(contenidoProforma(cotizacion('FCA')));
  assert.ok(!fca.some((l) => l.startsWith('Puerto de embarque')), 'FCA sin puerto de embarque');
  const uno = cotizacion('FCA');
  const soloUna = { ...uno, lineas: uno.lineas.slice(0, 1), toneladas: 250 } as typeof uno;
  assert.match(detalleMensajeProforma(contenidoProforma(soloUna))[0]!, /^Producto: .*, 250,00 TM$/);
});

/** F5 · Ejemplo del encargo (144/26): USD 23.690, 40 % de anticipo antes del despacho y saldo contra copias electrónicas. */
function proforma144(): Datos {
  const base = cotizacion('FCA');
  const l = linea(1, 'Harina integral de soya', 50, 473.8);
  return {
    ...base,
    c: {
      ...base.c, numero: 144, anticipo_pct: 40, saldo_dias: null, saldo_vence: 'contra_documentos', documentos_modo: 'copias_electronicas',
      anticipo_vence: 'antes_despacho', anticipo_medio: null, saldo_medio: null,
    },
    lineas: [l], total: l.subtotal, toneladas: 50,
  } as unknown as Datos;
}

test('F5 · 144/26: anticipo y saldo en filas separadas con el texto del encargo', () => {
  const p = contenidoProforma(proforma144());
  const pago = p.pago.flat();
  assert.equal(pago.find((d) => d.titulo === 'Anticipo')?.texto, '40 % de anticipo (USD 9.476,00) por transferencia bancaria, antes del despacho.');
  assert.equal(pago.find((d) => d.titulo === 'Saldo')?.texto, 'Saldo 60 % (USD 14.214,00) por transferencia bancaria, contra entrega de copias electrónicas de los documentos de embarque.');
  assert.equal(p.pagoTexto, '40 % de anticipo (USD 9.476,00) por transferencia bancaria, antes del despacho. Saldo 60 % (USD 14.214,00) por transferencia bancaria, contra entrega de copias electrónicas de los documentos de embarque.');
  assert.ok(!pago.some((d) => d.titulo === 'Términos de pago'), 'con anticipo y saldo no hay fila única');
});

test('F5 · 144/26 ocupa una sola hoja carta', async () => {
  assert.equal(hojas(await pdfProforma(proforma144())), 1);
});

test('F5 · otros términos: una sola fila «Términos de pago»', () => {
  const datos = proforma144();
  const p = contenidoProforma({ ...datos, c: { ...datos.c, terminos_pago: 'credito', saldo_vence: 'dias_desde', saldo_dias: 30, saldo_desde: 'factura' } } as Datos);
  const pago = p.pago.flat();
  assert.deepEqual(pago.map((d) => d.titulo).filter((t) => t !== 'Retraso en el recojo'), ['Términos de pago']);
  assert.equal(pago[0]!.texto, 'Crédito (USD 23.690,00) por transferencia bancaria, a 30 días desde la fecha de factura.');
});

test('F5 · el recargo por retraso solo sale con EXW o FCA', () => {
  const fca = contenidoProforma(proforma144()).pago.flat();
  assert.ok(fca.some((d) => d.titulo === 'Retraso en el recojo'), 'FCA: el comprador recoge');
  const cfr = contenidoProforma(cotizacion('CFR')).pago.flat();
  assert.ok(!cfr.some((d) => d.titulo === 'Retraso en el recojo'), 'CFR: sin recargo');
});

test('F5 · borrador: la validez muestra la fecha real (días hábiles sin feriados, hasta el fin del despacho)', () => {
  const datos = cotizacion('FCA');
  // Viernes 11/12/2026 + 2 días hábiles = martes 15/12/2026; con feriado el lunes 14, miércoles 16/12/2026.
  const borrador = { ...datos, c: { ...datos.c, emitida_en: null, vence_el: null, numero: null }, feriados: ['2026-12-14'] } as unknown as Datos;
  const p = contenidoProforma(borrador, '2026-12-11T15:00:00Z');
  assert.equal(p.clave[2]!.valor, '16/12/2026');
  assert.equal(p.validez, 'Hasta el 16/12/2026, si se emite hoy');
});

test('Fase 0 B · si la base no da los datos de la empresa, la proforma no se arma (no se guarda una copia con «Panel» sin logo)', async () => {
  baseResponde = false;
  try {
    await assert.rejects(pdfProforma(cotizacion('FCA')), (e: unknown) => e instanceof MarcaNoDisponible && /datos de la empresa/.test((e as Error).message));
  } finally {
    baseResponde = true;
  }
  // Con la base respondiendo vuelve a salir.
  assert.ok((await pdfProforma(cotizacion('FCA'))).length > 1000);
});

test('Proforma sobria · el Incoterm va con un detalle corto (el texto completo queda en el contrato)', () => {
  const regla = contenidoProforma(cotizacion('CFR')).entrega.flat().find((d) => d.titulo === 'Incoterms® 2020')!;
  assert.match(regla.fuerte!, /^CFR Buenaventura/);
  assert.equal(regla.texto, '· Costo y flete. El riesgo pasa al comprador a bordo en Arica, Chile.');
  const fca = contenidoProforma(cotizacion('FCA')).entrega.flat().find((d) => d.titulo === 'Incoterms® 2020')!;
  assert.ok(!fca.texto.includes('transporte principal'), 'FCA: sin el texto largo');
  assert.match(fca.texto, /^· Franco transportista\./);
});

test('Datos para el pago · el código SWIFT va en su propia celda, debajo de la cuenta', () => {
  const banco = contenidoProforma(proforma144()).banco!;
  assert.deepEqual(banco[0]!.map((d) => d.titulo), ['Beneficiario', 'Cuenta']);
  assert.ok(!banco[0]![1]!.texto.includes('SWIFT'), 'la cuenta ya no lleva el SWIFT');
  assert.deepEqual(banco[1]!.map((d) => d.titulo), ['Banco', 'Código SWIFT']);
  assert.equal(banco[1]![1]!.fuerte, 'XXXXPAPA');
  assert.equal(banco[2]![1]!.fuerte, 'SWIFT XXXXUS33 · ABA 000000000');
});
