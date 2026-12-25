import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { BYTES_MAXIMOS, EXTENSION, huella, revisarArchivo, rutaNueva, tipoReal } from '../src/lib/gd/archivo.ts';

const b = (t: string) => new Uint8Array(Buffer.from(t, 'latin1'));
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const DOC = '60000000-0000-4000-8000-000000000001';

test('la huella es la SHA-256 del contenido', () => {
  assert.equal(huella(b('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  assert.notEqual(huella(b('abc')), huella(b('abd')));
});

test('el tipo sale del contenido, no del nombre', () => {
  assert.equal(tipoReal(b('%PDF-1.7 ficticio')), 'application/pdf');
  assert.equal(tipoReal(new Uint8Array([0xff, 0xd8, 0xff, 0xe0])), 'image/jpeg');
  assert.equal(tipoReal(b('RIFF0000WEBPVP8 ')), 'image/webp');
  assert.equal(tipoReal(b('<?xml version="1.0"?><factura/>')), 'application/xml');
  assert.equal(tipoReal(b('PK\x03\x04 [Content_Types].xml xl/workbook.xml')), XLSX);
});

test('rechaza lo que no se admite: ejecutables, HTML, SVG, ZIP y libros con macros', () => {
  for (const t of ['MZ\x90\x00', '<!doctype html><script>', '<?xml version="1.0"?><svg onload="x">', 'PK\x03\x04 otra cosa', 'PK\x03\x04 [Content_Types].xml xl/workbook.xml xl/vbaProject.bin', 'texto suelto'])
    assert.equal(tipoReal(b(t)), null, t);
});

test('revisar: vacío, muy grande, tipo cambiado y XML con entidades externas', () => {
  assert.equal(revisarArchivo(b(''), 'application/pdf').ok, false);
  assert.equal(revisarArchivo(new Uint8Array(BYTES_MAXIMOS + 1), 'application/pdf').ok, false);
  assert.equal(revisarArchivo(b('%PDF-1.7'), 'image/png').ok, false);
  assert.equal(revisarArchivo(b('<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x SYSTEM "file:///etc/passwd">]><a>&x;</a>'), 'text/xml').ok, false);
  assert.deepEqual(revisarArchivo(b('%PDF-1.7'), 'application/pdf'), { ok: true, mime: 'application/pdf', sha256: huella(b('%PDF-1.7')), bytes: 8 });
});

test('la ruta es opaca, distinta cada vez y con la forma que exige la base', () => {
  const r = rutaNueva(DOC, 'application/pdf');
  assert.match(r, new RegExp(`^${DOC}/[0-9a-f-]{36}\\.pdf$`));
  assert.notEqual(r, rutaNueva(DOC, 'application/pdf'));
  assert.throws(() => rutaNueva('../otro', 'application/pdf'));
  assert.throws(() => rutaNueva(DOC, 'text/html'));
});

test('los tipos y el tamaño son los mismos que los del depósito', () => {
  const sql = readFileSync(new URL('../../../supabase/migrations/20280602000100_gd_deposito.sql', import.meta.url), 'utf8');
  const lista = /array\[('application\/pdf'[^\]]*)\]/.exec(sql)![1]!.match(/'[^']+'/g)!.map((x) => x.slice(1, -1));
  assert.deepEqual(new Set(lista), new Set([...Object.keys(EXTENSION), 'text/xml']));
  assert.ok(sql.includes(`false, ${BYTES_MAXIMOS},`));
});
