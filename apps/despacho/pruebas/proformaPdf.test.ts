import { test } from 'node:test';
import assert from 'node:assert/strict';
import { nombreArchivoProforma } from '../src/lib/proformaArchivo.ts';

test('nombre del PDF de la proforma: número con 3 cifras, año corto y versión desde la 2', () => {
  assert.equal(nombreArchivoProforma({ numero: 138, anio: 2026, version: 1 }), 'Proforma-138-26.pdf');
  assert.equal(nombreArchivoProforma({ numero: 7, anio: 2027, version: 2 }), 'Proforma-007-27-v2.pdf');
  assert.equal(nombreArchivoProforma({ numero: null, anio: null, version: 1 }), 'Proforma-borrador.pdf');
});
