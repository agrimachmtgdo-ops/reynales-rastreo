// Pruebas de los crudos (C0): node --experimental-strip-types supabase/functions/mercado-sunat/crudo.test.ts
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import { deflateRawSync } from 'node:zlib';
import { anioSemana, archivosDe, leerZip, rutaCrudo, rutaSiFalta, sha256Hex, sinCrudo } from './crudo.ts';
import { filaImportacion, semanasPublicadas } from './lector.ts';

// --- Rutas ----------------------------------------------------------------------
assert.equal(anioSemana('23291126'), '2026');
assert.equal(anioSemana('04100127'), '2027');
assert.throws(() => anioSemana('2329'), /Semana inválida/);
const sha = 'ab'.repeat(32);
assert.equal(rutaCrudo('23291126', 'ma23291126.zip', sha, false), 'SUNAT_PE/2026/23291126/ma23291126.zip');
assert.equal(rutaCrudo('23291126', 'ma23291126.zip', sha, true), 'SUNAT_PE/2026/23291126/abababababab/ma23291126.zip', 'otra versión del mismo archivo no pisa la anterior');
assert.throws(() => rutaCrudo('23291126', '../x.zip', sha, false), /inválido/);
assert.throws(() => rutaCrudo('23291126', 'a/b.zip', sha, false), /inválido/);

// --- Qué falta guardar ----------------------------------------------------------
const pagina = ['ma09151126', 'mb09151126', 'ma16221126', 'mb16221126'].map((n) => `<a href="${n}.zip">${n}</a>`).join('\n');
const visibles = archivosDe(semanasPublicadas(pagina));
assert.deepEqual(visibles.map((a) => a.archivo), ['ma09151126.zip', 'mb09151126.zip', 'ma16221126.zip', 'mb16221126.zip'], 'de la más antigua a la más reciente, ma antes que mb');
assert.equal(visibles[1].tipo, 'mb');
const guardados = [{ archivo: 'ma09151126.zip', sha256: '11'.repeat(32) }, { archivo: 'MB16221126.zip', sha256: '22'.repeat(32) }];
assert.deepEqual(sinCrudo(visibles, guardados).map((a) => a.archivo), ['mb09151126.zip', 'ma16221126.zip'],
  'el barrido toma solo los archivos sin crudo (aunque ya estén leídos)');
assert.equal(rutaSiFalta(visibles[0], '11'.repeat(32), guardados), null, 'el mismo hash no se vuelve a subir');
assert.equal(rutaSiFalta(visibles[0], '33'.repeat(32), guardados), `SUNAT_PE/2026/09151126/${'33'.repeat(6)}/ma09151126.zip`, 'contenido distinto: versión nueva');
assert.equal(rutaSiFalta(visibles[2], '44'.repeat(32), guardados), 'SUNAT_PE/2026/16221126/ma16221126.zip');

// --- SHA-256 igual al de Node ----------------------------------------------------
const muestra = new TextEncoder().encode('Aduanet SUNAT semana 23291126');
assert.equal(await sha256Hex(muestra), createHash('sha256').update(muestra).digest('hex'));

// --- Leer un ZIP completo en memoria (como al bajarlo o al reprocesar) -----------
type Def = [string, number];
const campos: Def[] = [['CODI_ADUAN', 3], ['ANO_PRESE', 2], ['NUME_CORRE', 6], ['NUME_SERIE', 4], ['PART_NANDI', 10], ['FOB_DOLPOL', 10], ['PESO_NETO', 10]];
function dbf(filas: string[][]): Uint8Array {
  const largoReg = 1 + campos.reduce((s, c) => s + c[1], 0);
  const largoEnc = 32 + 32 * campos.length + 1;
  const b = new Uint8Array(largoEnc + largoReg * filas.length + 1);
  const dv = new DataView(b.buffer);
  b[0] = 3; dv.setUint32(4, filas.length, true); dv.setUint16(8, largoEnc, true); dv.setUint16(10, largoReg, true);
  campos.forEach(([n, l], i) => {
    const p = 32 + 32 * i;
    for (let k = 0; k < n.length; k++) b[p + k] = n.charCodeAt(k);
    b[p + 11] = 67; b[p + 16] = l;
  });
  b[largoEnc - 1] = 0x0d;
  filas.forEach((f, r) => {
    let p = largoEnc + r * largoReg;
    b[p++] = 0x20;
    campos.forEach(([, l], i) => { const v = (f[i] ?? '').padEnd(l).slice(0, l); for (let k = 0; k < l; k++) b[p + k] = v.charCodeAt(k); p += l; });
  });
  b[b.length - 1] = 0x1a;
  return b;
}
function zip(nombre: string, datos: Uint8Array) {
  const comp = deflateRawSync(datos);
  const n = new TextEncoder().encode(nombre);
  const local = new Uint8Array(30 + n.length);
  const lv = new DataView(local.buffer);
  lv.setUint32(0, 0x04034b50, true); lv.setUint16(8, 8, true); lv.setUint16(26, n.length, true); local.set(n, 30);
  const cd = new Uint8Array(46 + n.length);
  const cv = new DataView(cd.buffer);
  cv.setUint32(0, 0x02014b50, true); cv.setUint16(10, 8, true); cv.setUint32(20, comp.length, true); cv.setUint32(24, datos.length, true);
  cv.setUint16(28, n.length, true); cv.setUint32(42, 0, true); cd.set(n, 46);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true); ev.setUint16(10, 1, true); ev.setUint32(12, cd.length, true); ev.setUint32(16, local.length + comp.length, true);
  const t = new Uint8Array(local.length + comp.length + cd.length + eocd.length);
  t.set(local, 0); t.set(comp, local.length); t.set(cd, local.length + comp.length); t.set(eocd, local.length + comp.length + cd.length);
  return t;
}
const filas: string[][] = [];
for (let i = 0; i < 1000; i++) filas.push(['262', '26', String(100000 + i), '1', i % 3 === 0 ? '1208100000' : (i % 3 === 1 ? '713319000' : '9999999999'), '1000', '2000']);
const z = zip('ma23291126.DBF', dbf(filas));

const lotes: Record<string, string>[][] = [];
const r = await leerZip(z, { subpartidas: new Set(['1208100000', '0713319000']), aduanas: new Set(['*']) }, async (f) => { lotes.push(f); }, 300);
assert.equal(r.lineas, 1000, 'lee todas las líneas del DBF');
const todas = lotes.flat();
assert.equal(todas.length, 667, 'solo las subpartidas vigiladas (mungo sin cero inicial incluido)');
assert.deepEqual(lotes.map((l) => l.length), [300, 300, 67], 'en lotes');
assert.equal(filaImportacion(todas[1]).subpartida, '0713319000');

const soloOtra = await leerZip(z, { subpartidas: new Set(['1208100000']), aduanas: new Set(['118']) }, async () => { throw new Error('no debía guardar'); });
assert.equal(soloOtra.lineas, 1000, 'otra aduana: lee todo y no guarda nada');

await assert.rejects(() => leerZip(z, { subpartidas: new Set(['1208100000']), aduanas: new Set(['*']) }, async () => { throw new Error('base caída'); }),
  /base caída/, 'un error al guardar se avisa');
await assert.rejects(() => leerZip(z.subarray(0, 200), { subpartidas: new Set(), aduanas: new Set(['*']) }, async () => {}), /ZIP/, 'un ZIP cortado se avisa');

// El mismo ZIP da el mismo hash (base para no guardarlo dos veces).
assert.equal(await sha256Hex(z), await sha256Hex(z.slice()));

console.log('✔ crudos de la SUNAT: todas las pruebas pasaron');
