import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cargaCorta, DOCUMENTOS_ENTREGA_DEFECTO, documentosEntrega, esReglaMaritima, REGLAS_INCOTERMS, resumenIncoterm, seguroFijo, textoEmbarquesParciales, textoSeguro, textoLugarCarga, textoRiesgo } from '../src/lib/incoterms.ts';
import { ayudaIncoterm } from '../src/lib/cotizaciones.ts';

const base = { lugar: 'Buenaventura, Colombia', carga: 'la planta de Yacuiba', puertoEmbarque: 'Arica, Chile' };

test('I2 · CFR: texto del encargo, con puerto de embarque y destino', () => {
  const t = textoRiesgo('CFR', base);
  assert.ok(t.startsWith('El vendedor entrega la mercadería a bordo del buque en Arica, Chile, y contrata y paga el flete marítimo hasta Buenaventura, Colombia. El riesgo pasa al comprador cuando la mercadería queda a bordo en Arica, Chile.'));
  assert.match(t, /El vendedor hace el despacho de exportación y el comprador el de importación\./);
});

test('I2 · CIF: seguro del vendedor, Cláusulas C, 110 %', () => {
  const t = textoRiesgo('CIF', base);
  assert.match(t, /a bordo del buque en Arica, Chile/);
  assert.match(t, /flete marítimo hasta Buenaventura, Colombia/);
  assert.match(t, /seguro a favor del comprador con cobertura mínima de las Cláusulas C del Instituto/);
  assert.match(t, /110 %/);
  assert.match(t, /queda a bordo en Arica, Chile/);
});

test('I2 · CIP: Cláusulas A, 110 %, riesgo al primer transportista en la planta', () => {
  const t = textoRiesgo('CIP', { lugar: 'Puno, Perú', carga: 'la planta de Yacuiba' });
  assert.match(t, /transporte hasta Puno, Perú/);
  assert.match(t, /Cláusulas A del Instituto/);
  assert.match(t, /110 %/);
  assert.match(t, /primer transportista en la planta de Yacuiba/);
  assert.doesNotMatch(t, /Cláusulas C/);
});

test('I2 · CPT: vendedor paga el transporte, riesgo al primer transportista', () => {
  const t = textoRiesgo('CPT', { lugar: 'Desaguadero, lado peruano (Perú)', carga: 'la planta de Monteagudo' });
  assert.match(t, /El vendedor contrata y paga el transporte hasta Desaguadero, lado peruano \(Perú\)/);
  assert.match(t, /primer transportista en la planta de Monteagudo/);
  assert.doesNotMatch(t, /seguro/);
});

test('I2 · FOB y FAS nombran el puerto; sin puerto toman el lugar nombrado', () => {
  const fob = textoRiesgo('FOB', { lugar: 'Arica, Chile', carga: 'x' });
  assert.match(fob, /a bordo del buque designado por el comprador en Arica, Chile/);
  assert.match(fob, /El comprador contrata y paga el flete marítimo/);
  assert.match(fob, /queda a bordo en Arica, Chile/);
  const fas = textoRiesgo('FAS', { lugar: 'Arica, Chile', carga: 'x', puertoEmbarque: 'Iquique, Chile' });
  assert.match(fas, /al costado del buque designado por el comprador en Iquique, Chile/);
  assert.match(fas, /queda al costado del buque en Iquique, Chile/);
});

test('I2 · CFR sin puerto anotado dice «el puerto de embarque», no el destino', () => {
  const t = textoRiesgo('CFR', { lugar: 'Buenaventura, Colombia', carga: 'x' });
  assert.match(t, /a bordo del buque en el puerto de embarque/);
  assert.doesNotMatch(t, /a bordo del buque en Buenaventura/);
});

test('I2 · FCA: en planta carga el transporte del comprador; en otro lugar entrega en su vehículo listo para descargar', () => {
  const planta = textoRiesgo('FCA', { lugar: 'Planta Yacuiba, Bolivia', carga: 'x', lugarEsPlanta: true });
  assert.match(planta, /cargada en el medio de transporte del comprador en Planta Yacuiba, Bolivia/);
  assert.match(planta, /El comprador contrata y paga el transporte principal/);
  const otro = textoRiesgo('FCA', { lugar: 'El Alto, Bolivia', carga: 'x', lugarEsPlanta: false });
  assert.match(otro, /en su propio vehículo hasta El Alto, Bolivia/);
  assert.match(otro, /lista para descargar/);
  assert.match(otro, /El comprador contrata y paga el transporte principal desde El Alto, Bolivia/);
});

test('I2 · EXW: el comprador retira sin carga del vendedor y hace ambos despachos', () => {
  const t = textoRiesgo('EXW', { lugar: 'Planta Yacuiba', carga: 'la planta de Yacuiba' });
  assert.match(t, /a disposición del comprador en la planta de Yacuiba, sin cargarla/);
  assert.match(t, /El comprador contrata y paga todo el transporte/);
  assert.match(t, /El comprador hace el despacho de exportación y el de importación\./);
});

test('I2 · DAP, DPU y DDP: transporte del vendedor; DDP con importación del vendedor', () => {
  const dap = textoRiesgo('DAP', { lugar: 'Lima, Perú', carga: 'x' });
  assert.match(dap, /lista para descargar; la descarga es del comprador/);
  assert.match(dap, /el comprador el de importación/);
  const dpu = textoRiesgo('DPU', { lugar: 'Lima, Perú', carga: 'x' });
  assert.match(dpu, /descarga allí la mercadería/);
  assert.match(dpu, /ya descargada/);
  const ddp = textoRiesgo('DDP', { lugar: 'Lima, Perú', carga: 'x' });
  assert.match(ddp, /paga los derechos e impuestos de importación/);
  assert.match(ddp, /El vendedor hace el despacho de exportación y el de importación\./);
});

test('I2 · las 11 reglas tienen texto; las desconocidas, vacío', () => {
  for (const r of REGLAS_INCOTERMS) {
    const t = textoRiesgo(r, base);
    assert.ok(t.length > 40, r);
    assert.match(t, /riesgo pasa al comprador/i, r);
    assert.match(t, /despacho de exportación/, r);
  }
  assert.equal(textoRiesgo('XYZ', base), '');
  assert.equal(resumenIncoterm('XYZ'), null);
});

test('I2 · resumen por regla: flete, despachos y seguro', () => {
  assert.deepEqual(resumenIncoterm('EXW'), { flete: 'comprador', exportacion: 'comprador', importacion: 'comprador', seguro: null });
  assert.equal(resumenIncoterm('FCA')!.flete, 'comprador');
  assert.equal(resumenIncoterm('FOB')!.flete, 'comprador');
  assert.equal(resumenIncoterm('CFR')!.flete, 'vendedor');
  assert.equal(resumenIncoterm('DDP')!.importacion, 'vendedor');
  assert.match(resumenIncoterm('CIF')!.seguro!, /Cláusulas C/);
  assert.match(resumenIncoterm('CIP')!.seguro!, /Cláusulas A/);
  assert.deepEqual(REGLAS_INCOTERMS.filter(esReglaMaritima), ['FAS', 'FOB', 'CFR', 'CIF']);
});

test('I2 · ayuda del formulario: misma regla con el nombre de la empresa y el cliente', () => {
  const a = ayudaIncoterm('CFR', base, 'Acme')!;
  assert.ok(a.startsWith('En CFR: Acme entrega la mercadería a bordo del buque en Arica, Chile'));
  assert.match(a, /El riesgo pasa al cliente/);
  assert.match(a, /Acme hace el despacho de exportación y el cliente el de importación/);
  assert.doesNotMatch(a, /vendedor|comprador/);
  for (const r of REGLAS_INCOTERMS) assert.doesNotMatch(ayudaIncoterm(r, base, 'Acme')!, /vendedor|comprador/, r);
  assert.equal(ayudaIncoterm('XYZ', base, 'Acme'), null);
});

const exportador = { razon_social: 'Industrias Reynales', ciudad: 'Yacuiba, Tarija', lugar_emision: 'Yacuiba', pais: 'Bolivia' };

test('I6 · lugar de carga: planta con el nombre de la empresa; otro lugar, sin «Planta»', () => {
  const monteagudo = { nombre: 'Planta Monteagudo', ciudad: 'Monteagudo', pais: 'BO', tipo: 'fabrica' };
  assert.equal(textoLugarCarga(monteagudo, exportador), 'Planta Industrias Reynales, Monteagudo, Bolivia');
  assert.equal(cargaCorta(monteagudo, exportador), 'la planta de Monteagudo');
  const scz = { nombre: 'Almacén Santa Cruz', ciudad: 'Santa Cruz de la Sierra', pais: 'BO', tipo: 'destino' };
  assert.equal(textoLugarCarga(scz, exportador), 'Almacén Santa Cruz, Santa Cruz de la Sierra, Bolivia');
  assert.equal(cargaCorta(scz, exportador), 'Almacén Santa Cruz, Santa Cruz de la Sierra, Bolivia');
  assert.doesNotMatch(textoLugarCarga(scz, exportador), /Planta Industrias Reynales/);
});

test('I6 · sin lugar de carga (cotizaciones anteriores) se usa Configuración, como antes', () => {
  assert.equal(textoLugarCarga(null, exportador), 'Planta Industrias Reynales, Yacuiba, Tarija, Bolivia');
  assert.equal(cargaCorta(null, exportador), 'la planta de Yacuiba');
});

test('I6 · la frase del riesgo usa el lugar de carga', () => {
  const scz = { nombre: 'Almacén Santa Cruz', ciudad: 'Santa Cruz de la Sierra', pais: 'BO', tipo: 'destino' };
  const t = textoRiesgo('CPT', { lugar: 'Puno, Perú', carga: cargaCorta(scz, exportador) });
  assert.match(t, /primer transportista en Almacén Santa Cruz, Santa Cruz de la Sierra, Bolivia/);
});

test('I7 · embarques parciales: permitidos, no permitidos, con detalle y sin dato', () => {
  assert.equal(textoEmbarquesParciales(true, null), 'Embarques parciales: permitidos.');
  assert.equal(textoEmbarquesParciales(false, ' un solo contenedor '), 'Embarques parciales: no permitidos (un solo contenedor).');
  assert.equal(textoEmbarquesParciales(true, 'hasta 3 embarques'), 'Embarques parciales: permitidos (hasta 3 embarques).');
  assert.equal(textoEmbarquesParciales(null), 'Embarques parciales permitidos.');
});

test('I3 · seguro: fijo del vendedor en CIF y CIP con su cobertura; CFR y FOB dicen hasta dónde va el riesgo', () => {
  assert.equal(seguroFijo('CIF'), 'vendedor');
  assert.equal(seguroFijo('cip'), 'vendedor');
  assert.equal(seguroFijo('CFR'), null);
  assert.match(textoSeguro('CIF', 'Por cuenta del comprador'), /^Por cuenta del vendedor: .*Cláusulas C.*110 %/);
  assert.match(textoSeguro('CIP', 'Por cuenta del comprador'), /^Por cuenta del vendedor: .*Cláusulas A.*110 %/);
  assert.equal(textoSeguro('CFR', 'Por cuenta del comprador', 'Arica, Chile'),
    'Por cuenta del comprador. El vendedor asume el riesgo hasta que la mercadería queda a bordo en Arica, Chile.');
  assert.match(textoSeguro('FOB', 'Por cuenta del comprador', null), /a bordo en el puerto de embarque\.$/);
  assert.equal(textoSeguro('CPT', 'Por cuenta del comprador'), 'Por cuenta del comprador');
});

test('I5 · documentos según la regla: B/L en marítimas, póliza en CIF y CIP, sin repetir', () => {
  const base = 'Factura comercial, certificado de origen y lista de empaque.';
  assert.equal(documentosEntrega(base, 'CPT'), base);
  assert.equal(documentosEntrega(base, 'CFR'), 'Factura comercial, certificado de origen, lista de empaque y conocimiento de embarque (B/L).');
  assert.equal(documentosEntrega(base, 'CIF'), 'Factura comercial, certificado de origen, lista de empaque, conocimiento de embarque (B/L) y póliza o certificado de seguro.');
  assert.equal(documentosEntrega(base, 'CIP'), 'Factura comercial, certificado de origen, lista de empaque y póliza o certificado de seguro.');
  assert.equal(documentosEntrega('Factura comercial y B/L', 'FOB'), 'Factura comercial y B/L.');
  assert.equal(documentosEntrega('Factura, B/L y póliza de seguro.', 'CIF'), 'Factura, B/L y póliza de seguro.');
  assert.equal(documentosEntrega('Factura comercial', 'FAS'), 'Factura comercial y conocimiento de embarque (B/L).');
  // Sin lista de la empresa se parte de la lista por defecto.
  assert.ok(documentosEntrega(null, 'FOB').startsWith(DOCUMENTOS_ENTREGA_DEFECTO.slice(0, 40)));
  assert.match(documentosEntrega('', 'FOB'), /certificado de análisis \(COA\) por lote y conocimiento de embarque \(B\/L\)\.$/);
  for (const r of ['EXW', 'FCA', 'CPT', 'DAP', 'DPU', 'DDP']) assert.equal(documentosEntrega(base, r), base, r);
});
