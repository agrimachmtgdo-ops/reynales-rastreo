// Pruebas del lector: node --experimental-strip-types supabase/functions/mercado-sunat/lector.test.ts
import { strict as assert } from 'node:assert';
import { deflateRawSync } from 'node:zlib';
import {
  entradaZip, fecha, filaImportacion, filaItem, inicioDatos, LectorDbf, numero, ordenSemana, partida, semanasPublicadas, texto,
} from './lector.ts';

// --- Semanas publicadas ------------------------------------------------------
const pagina = ['ma09151126', 'mb09151126', 'ma23291126', 'ma16221126', 'MA02081126', 'ma30061226', 'x23291126']
  .map((n) => `<a href="${n}.zip">${n}</a>`).join('\n');
const sem = semanasPublicadas(pagina);
assert.deepEqual(sem.map((s) => s.semana), ['02081126', '09151126', '16221126', '23291126', '30061226'], 'ordenadas de la más antigua a la más reciente, sin repetir');
assert.equal(sem[3].ma, 'ma23291126.zip');
assert.equal(sem[3].mb, 'mb23291126.zip');
assert.equal(semanasPublicadas(pagina, 2).length, 2, 'se queda con las más recientes');
assert.equal(ordenSemana('23291126'), '261129');

// --- DBF sintético -------------------------------------------------------------
type Def = [string, number];
const camposMa: Def[] = [['CODI_ADUAN', 3], ['ANO_PRESE', 2], ['NUME_CORRE', 6], ['FECH_INGSI', 8], ['LIBR_TRIBU', 11],
  ['DNOMBRE', 40], ['FECH_LLEGA', 8], ['PAIS_ORIGE', 2], ['NUME_SERIE', 4], ['PART_NANDI', 10], ['DESC_COMER', 30],
  ['FOB_DOLPOL', 14], ['FLE_DOLAR', 11], ['SEG_DOLAR', 11], ['PESO_NETO', 14], ['QUNICOM', 14], ['TUNICOM', 3]];

function dbf(campos: Def[], filas: string[][], borrados = new Set<number>()): Uint8Array {
  const largoReg = 1 + campos.reduce((s, c) => s + c[1], 0);
  const largoEnc = 32 + 32 * campos.length + 1;
  const b = new Uint8Array(largoEnc + largoReg * filas.length + 1);
  const dv = new DataView(b.buffer);
  b[0] = 3;
  dv.setUint32(4, filas.length, true);
  dv.setUint16(8, largoEnc, true);
  dv.setUint16(10, largoReg, true);
  campos.forEach(([n, l], i) => {
    const p = 32 + 32 * i;
    for (let k = 0; k < n.length; k++) b[p + k] = n.charCodeAt(k);
    b[p + 11] = 'C'.charCodeAt(0);
    b[p + 16] = l;
  });
  b[largoEnc - 1] = 0x0d;
  filas.forEach((f, r) => {
    let p = largoEnc + r * largoReg;
    b[p++] = borrados.has(r) ? 0x2a : 0x20;
    campos.forEach(([, l], i) => {
      const v = (f[i] ?? '').padEnd(l).slice(0, l);
      for (let k = 0; k < l; k++) b[p + k] = v.charCodeAt(k);
      p += l;
    });
  });
  b[b.length - 1] = 0x1a;
  return b;
}

const filasMa = [
  ['262', '26', '012345', '20261126', '20609017121', 'ALIMENTOS Y INDUSTRIAS APAZA', '20261126', 'BO', '   1', '1208100000', 'HARINA DE SOYA', '     56840.000', '   1160.000', '    710.500', '    116000.000', '       116.000', 'TM'],
  ['118', '26', '099999', '20261127', '20100000001', 'OTRO CALLAO', '0', 'AR', '   1', '1208100000', 'HARINA', '1', '0', '0', '1', '1', 'KG'],
  ['262', '26', '012346', '20261127', '20100000002', 'TORTA SA', '0', 'BO', '   2', '2304000000', 'TORTA DE SOYA', '1', '0', '0', '1', '1', 'TM'],
  ['262', '26', '012347', '20261128', '20100000003', 'GRANO SAC', '00000000', 'BO', '   1', '1201900000', 'SOYA EN GRANO', '40000', '0', '0', '100000', '100', 'TM'],
  ['262', '26', '012348', '20261128', '20100000004', 'BORRADO', '0', 'BO', '   1', '1208100000', 'X', '1', '0', '0', '1', '1', 'TM'],
];
const plano = dbf(camposMa, filasMa, new Set([4]));

function leer(bytes: Uint8Array, tam: number) {
  const vistos: Record<string, string>[] = [];
  const l: LectorDbf = new LectorDbf((b, p) => {
    const ad = texto(b, p, l.campo('CODI_ADUAN'));
    const pa = texto(b, p, l.campo('PART_NANDI'));
    if (ad === '262' && (pa === '1208100000' || pa === '1201900000')) vistos.push(l.fila(b, p));
  });
  for (let i = 0; i < bytes.length && !l.terminado; i += tam) l.agregar(bytes.subarray(i, i + tam));
  return { l, vistos };
}

// Trozos de todos los tamaños: el resultado es el mismo (registros partidos entre trozos).
for (const tam of [1, 7, 31, 64, 113, 1000, 100000]) {
  const { l, vistos } = leer(plano, tam);
  assert.equal(l.registros, 5, `encabezado (${tam})`);
  assert.equal(l.leidos, 5, `lee todas las líneas (${tam})`);
  assert.deepEqual(vistos.map((v) => v.NUME_CORRE), ['012345', '012347'], `filtra Desaguadero y subpartidas, sin borrados (${tam})`);
}

const { vistos } = leer(plano, 50);
const im = filaImportacion(vistos[0]);
assert.equal(im.aduana, '262');
assert.equal(im.numero, '012345', 'conserva los ceros a la izquierda');
assert.equal(im.serie, 1);
assert.equal(im.fecha_numeracion, '2026-11-26');
assert.equal(im.fecha_llegada, '2026-11-26');
assert.equal(im.importador_ruc, '20609017121');
assert.equal(im.fob_usd, 56840);
assert.equal(im.flete_usd, 1160);
assert.equal(im.seguro_usd, 710.5);
assert.equal(im.peso_neto_kg, 116000);
assert.equal(im.unidad, 'TM');
assert.equal(im.desc_material, null, 'campo ausente → vacío');
const g = filaImportacion(vistos[1]);
assert.equal(g.fecha_llegada, null, 'fecha 00000000 → vacía');

assert.equal(fecha('0'), null);
assert.equal(fecha('20261340'), null, 'fecha imposible → vacía');
assert.equal(numero(''), null);
assert.equal(numero('  12.5 '), 12.5);
assert.equal(numero('abc'), null);

// Ítems.
const it = filaItem({ CODI_ADUAN: '262', ANO_PRESE: '26', NUME_CORRE: '012345', NUME_SECUP: '1', NUME_SECUF: '2', NUME_ITEM: '3',
  FECH_INGSI: '20261126', NOMB_PROVE: 'INDUSTRIAS CAICO', PART_NANDI: '1208100000', MARC_COMER: 'CAICO', VFOB_UNITA: '490.000000',
  TERM_TRANS: 'FCA', LUGA_TRANS: 'EL ALTO', CANT_MERCD: '116.000000', UNID_MERCD: 'TM' });
assert.deepEqual([it.sec_proveedor, it.sec_factura, it.item, it.proveedor, it.marca, it.fob_unitario_usd, it.incoterm, it.lugar_entrega],
  [1, 2, '3', 'INDUSTRIAS CAICO', 'CAICO', 490, 'FCA', 'EL ALTO']);

// Un campo que falta se avisa claro (la SUNAT cambió el formato).
const sinPartida = dbf([['CODI_ADUAN', 3]], [['262']]);
assert.throws(() => leer(sinPartida, 10), /PART_NANDI/);

// --- ZIP: índice central y datos comprimidos ------------------------------------
function zip(nombre: string, datos: Uint8Array) {
  const comp = deflateRawSync(datos);
  const n = new TextEncoder().encode(nombre);
  const local = new Uint8Array(30 + n.length);
  const lv = new DataView(local.buffer);
  lv.setUint32(0, 0x04034b50, true); lv.setUint16(8, 8, true); lv.setUint16(26, n.length, true);
  // tamaños en 0 en el encabezado local (como hace la SUNAT): hay que leerlos del índice central
  const cd = new Uint8Array(46 + n.length);
  const cv = new DataView(cd.buffer);
  cv.setUint32(0, 0x02014b50, true); cv.setUint16(10, 8, true);
  cv.setUint32(20, comp.length, true); cv.setUint32(24, datos.length, true); cv.setUint16(28, n.length, true); cv.setUint32(42, 0, true);
  cd.set(n, 46); local.set(n, 30);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true); ev.setUint16(10, 1, true); ev.setUint32(12, cd.length, true);
  ev.setUint32(16, local.length + comp.length, true);
  const total = new Uint8Array(local.length + comp.length + cd.length + eocd.length);
  total.set(local, 0); total.set(comp, local.length); total.set(cd, local.length + comp.length); total.set(eocd, local.length + comp.length + cd.length);
  return total;
}

const z = zip('ma23291126.DBF', plano);
const cola = z.subarray(Math.max(0, z.length - 4096));
const ent = entradaZip(cola, z.length);
assert.equal(ent.nombre, 'ma23291126.DBF');
assert.equal(ent.metodo, 8);
assert.equal(ent.tamano, plano.length);
const ini = inicioDatos(z.subarray(ent.local, ent.local + 30), ent.local);
const comprimido = z.subarray(ini, ini + ent.comprimido);

// Descompresión en flujo como en la función (DecompressionStream).
const flujo = new Blob([comprimido]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
const lector = flujo.getReader();
const vistosZ: string[] = [];
const l2: LectorDbf = new LectorDbf((b, p) => {
  if (texto(b, p, l2.campo('CODI_ADUAN')) === '262') vistosZ.push(texto(b, p, l2.campo('NUME_CORRE')));
});
while (!l2.terminado) {
  const { value, done } = await lector.read();
  if (done || !value) break;
  l2.agregar(value);
}
assert.deepEqual(vistosZ, ['012345', '012346', '012347'], 'lee el DBF dentro del ZIP');
assert.throws(() => entradaZip(new Uint8Array(100), 100), /ZIP/);

// Partidas de los capítulos 01–09: la SUNAT las guarda sin el cero inicial.
assert.equal(partida('713319000'), '0713319000', 'poroto mungo sin cero inicial');
assert.equal(partida(' 713339200'), '0713339200', 'con espacio a la izquierda');
assert.equal(partida('1208100000'), '1208100000', 'harina queda igual');
assert.equal(partida(''), '', 'vacío queda vacío');
assert.equal(filaImportacion({ PART_NANDI: '713319000' } as Record<string, string>).subpartida, '0713319000', 'la fila guarda 10 dígitos');
assert.equal(filaItem({ PART_NANDI: '713319000' } as Record<string, string>).subpartida, '0713319000', 'el ítem guarda 10 dígitos');

console.log('✔ lector de la SUNAT: todas las pruebas pasaron');
