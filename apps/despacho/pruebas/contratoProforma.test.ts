import { test } from 'node:test';
import assert from 'node:assert/strict';
import { register } from 'node:module';
import { documentosExportacionVendedor, entregaDocumentosPorRegla } from '../src/lib/incoterms.ts';

/** Texto de la cláusula de la plantilla v2 (borrador, aprobado por Ronald el 2026-12-04). */
const PLANTILLA_ENTREGA = 'El vendedor envía al comprador, dentro de los 5 días hábiles siguientes a cada despacho, los documentos de exportación a su cargo: factura comercial, certificados, DEX y, cuando el vendedor contrata el transporte, CRT y MIC/DTA. El comprador envía al vendedor copia de su declaración de importación dentro de los 25 días siguientes a cada despacho, como constancia de llegada.';

test('E4 · documentos de exportación del vendedor según la regla', () => {
  assert.match(documentosExportacionVendedor('CFR', 'Arica, Chile'), /CRT y MIC\/DTA del tramo por carretera hasta Arica, Chile y el conocimiento de embarque \(B\/L\)$/);
  assert.match(documentosExportacionVendedor('FOB', null), /hasta el puerto de embarque y el conocimiento de embarque \(B\/L\)$/);
  assert.match(documentosExportacionVendedor('CIF', 'Arica, Chile'), /póliza o el certificado de seguro y el conocimiento de embarque/);
  assert.equal(documentosExportacionVendedor('CPT'), 'factura comercial, certificados, DEX, CRT y MIC/DTA');
  assert.equal(documentosExportacionVendedor('CIP'), 'factura comercial, certificados, DEX, la póliza o el certificado de seguro, CRT y MIC/DTA');
  assert.doesNotMatch(documentosExportacionVendedor('DAP'), /B\/L/);
  assert.match(documentosExportacionVendedor('FCA'), /^factura comercial, certificados y DEX/);
  assert.match(documentosExportacionVendedor('EXW'), /DEX corren por cuenta del comprador/);
});

test('E4 · «Entrega de documentos»: cambia solo la lista, los plazos quedan', () => {
  const cfr = entregaDocumentosPorRegla(PLANTILLA_ENTREGA, 'CFR', 'Arica, Chile');
  assert.match(cfr, /a su cargo: factura comercial, certificados, DEX, CRT y MIC\/DTA del tramo por carretera hasta Arica, Chile y el conocimiento de embarque \(B\/L\)\. El comprador/);
  assert.match(cfr, /5 días hábiles/);
  assert.match(cfr, /25 días siguientes/);
  const cpt = entregaDocumentosPorRegla(PLANTILLA_ENTREGA, 'CPT');
  assert.match(cpt, /a su cargo: factura comercial, certificados, DEX, CRT y MIC\/DTA\. El comprador/);
  assert.doesNotMatch(cpt, /B\/L/);
  assert.equal(entregaDocumentosPorRegla('Texto propio sin la frase.', 'CFR', 'Arica'), 'Texto propio sin la frase.');
});

// El contrato completo: se arma con el cargador de .tsx (alias «@/» y «server-only»).
register('./cargadorTsx.mjs', import.meta.url);
const { armarContrato } = await import('../src/lib/contrato.ts');
type Datos = Parameters<typeof armarContrato>[0];

const exportador = { razon_social: 'Industrias de Ejemplo', titular: 'Titular de ejemplo', nit: '1234567019', ciudad: 'Yacuiba', pais: 'Bolivia', lugar_emision: 'Yacuiba', banco: 'Banco de ejemplo' };
const datos = (x: Record<string, unknown>): Datos => ({
  c: {
    id: 'c1', numero: 143, anio: 2026, version: 1, estado: 'aprobada', moneda: 'USD', incoterm: 'CFR',
    emitida_en: '2026-12-10T12:00:00Z', aprobada_en: '2026-12-11T12:00:00Z', despacho_desde: '2027-01-05', despacho_hasta: '2027-01-30',
    terminos_pago: 'anticipado', medio_pago: 'transferencia', seguro: 'comprador',
    cliente: { razon_social: 'Comprador de ejemplo', nit_ruc: '900123456', pais: 'CO', direccion: 'Calle 1, Cali' },
    lugar: { nombre: 'Buenaventura', ciudad: 'Buenaventura', pais: 'CO', tipo: 'puerto' },
    puerto: { nombre: 'Arica', ciudad: 'Arica', pais: 'CL', tipo: 'puerto' },
    carga: { nombre: 'Almacén Santa Cruz', ciudad: 'Santa Cruz', pais: 'BO', tipo: 'almacen' },
    embarques_parciales: false, embarques_parciales_detalle: null,
    ...x,
  },
  lineas: [{ orden: 1, producto_id: 'p1', toneladas: 29, tolerancia_pct: 5, neto: 500, subtotal: 14500, presentacion: 'Sacos de 50 kg', producto: { nombre: 'Harina de ejemplo' }, ficha: null }],
  total: 14500, toneladas: 29, exportador,
} as unknown as Datos);
const plantilla = {
  version: 2, estado: 'vigente' as const, clausulas: [
    { titulo: 'Despacho', texto: 'Embarques parciales permitidos. Por cada semana de retraso del comprador en el recojo se aplica un recargo de {recargo_pct_semana} % del valor, hasta un máximo de {recargo_tope_pct} %.' },
    { titulo: 'Entrega de documentos', texto: PLANTILLA_ENTREGA },
  ],
};
const clausula = (k: ReturnType<typeof armarContrato>, t: string) => k.clausulas.find((x) => x.titulo === t)?.texto ?? '';

test('E4 · el contrato lleva los mismos datos que la proforma (CFR con carga en Santa Cruz y embarque en Arica)', () => {
  const k = armarContrato(datos({}), plantilla);
  assert.match(clausula(k, 'Puerto de embarque'), /Arica/);
  assert.match(clausula(k, 'Lugar de carga'), /Santa Cruz/);
  assert.equal(clausula(k, 'Despacho'), 'Embarques parciales: no permitidos.');
  assert.match(clausula(k, 'Documentos que se entregan'), /conocimiento de embarque \(B\/L\)\.$/);
  assert.match(clausula(k, 'Entrega de documentos'), /hasta Arica.* y el conocimiento de embarque \(B\/L\)\./);
  assert.ok(!k.clausulas.some((x) => x.titulo === 'Embarques parciales'), 'la plantilla ya nombra los embarques: no se repite');
});

test('E4 · regla terrestre: CRT y MIC/DTA sin B/L; embarques parciales con detalle', () => {
  const k = armarContrato(datos({ incoterm: 'CPT', lugar: { nombre: 'Desaguadero', ciudad: 'Desaguadero', pais: 'PE', tipo: 'frontera' }, puerto: null, embarques_parciales: true, embarques_parciales_detalle: 'hasta 3 embarques' }), plantilla);
  assert.match(clausula(k, 'Entrega de documentos'), /a su cargo: factura comercial, certificados, DEX, CRT y MIC\/DTA\./);
  assert.doesNotMatch(clausula(k, 'Documentos que se entregan'), /B\/L/);
  assert.match(clausula(k, 'Despacho'), /^Embarques parciales: permitidos \(hasta 3 embarques\)\./);
  assert.ok(!k.clausulas.some((x) => x.titulo === 'Puerto de embarque'));
});

test('E4 · plantilla sin frase de embarques: se agrega la cláusula propia', () => {
  const k = armarContrato(datos({}), { ...plantilla, clausulas: [{ titulo: 'Reclamos', texto: 'Por escrito.' }] });
  assert.equal(clausula(k, 'Embarques parciales'), 'No permitidos.');
});
