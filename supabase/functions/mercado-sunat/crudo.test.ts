// Pruebas de los crudos (C0): node --experimental-strip-types supabase/functions/mercado-sunat/crudo.test.ts
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import { deflateRawSync } from 'node:zlib';
import {
  anioSemana, anotarFallo, archivosDe, borrarTareaBarrido, crc32, CRUDOS_BARRIDO_POR_LLAMADA, enTrozos, estructuraZip, faltaMigracion,
  intentable, juntarCuerpo, largoAnunciado, leerZip, MARGEN_MEMORIA_BYTES, MAX_MEMORIA_EN_USO_BYTES, MAX_ZIP_BYTES, memoriaAlcanza,
  msParaBajar, pedidoReprocesar, pendientesCrudo, quedaTiempo, rutaCrudo, rutaSiFalta, sha256Hex, sinCrudo, transporteComprimido,
  TROZO_ZIP, TURNO_BARRIDO_MS, turnoBarrido, validarZip, yaExiste, type Archivo, type Fallos,
} from './crudo.ts';
import { filaImportacion, semanasPublicadas } from './lector.ts';

// --- Rutas ----------------------------------------------------------------------
assert.equal(anioSemana('23291126'), '2026');
assert.equal(anioSemana('04100127'), '2027');
assert.throws(() => anioSemana('2329'), /Semana inválida/);
const sha = 'ab'.repeat(32);
assert.equal(rutaCrudo('23291126', 'ma23291126.zip', sha, false), 'SUNAT_PE/2026/23291126/ma23291126.zip');
assert.equal(rutaCrudo('23291126', 'ma23291126.zip', sha, true), `SUNAT_PE/2026/23291126/${sha}/ma23291126.zip`, 'otra versión del mismo archivo va en la carpeta de su hash');
assert.throws(() => rutaCrudo('23291126', 'ma23291126.zip', 'xyz', true), /SHA-256/);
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
assert.equal(rutaSiFalta(visibles[0], '33'.repeat(32), guardados), `SUNAT_PE/2026/09151126/${'33'.repeat(32)}/ma09151126.zip`, 'contenido distinto: versión nueva');
assert.equal(rutaSiFalta(visibles[2], '44'.repeat(32), guardados), 'SUNAT_PE/2026/16221126/ma16221126.zip');

// --- SHA-256 igual al de Node ----------------------------------------------------
const muestra = new TextEncoder().encode('Aduanet SUNAT semana 23291126');
assert.equal(await sha256Hex(muestra), createHash('sha256').update(muestra).digest('hex'));
{
  // Más de 1 MB (se suma por partes) y sobre una vista dentro de un arreglo más grande.
  const grande = new Uint8Array(3 * 1024 * 1024 + 17);
  for (let i = 0; i < grande.length; i++) grande[i] = (i * 31 + (i >>> 11)) & 0xff;
  const vista = grande.subarray(5, grande.length - 3);
  assert.equal(await sha256Hex(vista), createHash('sha256').update(vista).digest('hex'), 'SHA-256 por partes = de una vez');
  assert.equal(await sha256Hex(new Uint8Array(0)), createHash('sha256').update(new Uint8Array(0)).digest('hex'), 'vacío');
}

// --- ZIP en trozos chicos (no new Blob([...]).stream(), que en Deno lo entrega de una vez) ---
{
  const datos = new Uint8Array(10_000);
  for (let i = 0; i < datos.length; i++) datos[i] = i & 0xff;
  const vista = datos.subarray(100, 9_900);
  const trozos: Uint8Array[] = [];
  const lector = enTrozos(vista, 1024).getReader();
  for (;;) { const { value, done } = await lector.read(); if (done) break; trozos.push(value); }
  assert.ok(trozos.every((t) => t.length <= 1024), 'ningún trozo pasa el tamaño pedido');
  assert.equal(trozos.length, Math.ceil(vista.length / 1024));
  assert.deepEqual(Buffer.concat(trozos), Buffer.from(vista), 'los trozos juntos son los datos, en orden');
  assert.equal(trozos[0].buffer, datos.buffer, 'son vistas del mismo arreglo (sin copiarlo)');
  assert.equal(datos[150], 150, 'los datos quedan intactos');
  const vacio = enTrozos(new Uint8Array(0)).getReader();
  assert.equal((await vacio.read()).done, true, 'sin datos: termina de una');
  assert.equal(TROZO_ZIP, 4096, 'el ZIP pasa a la descompresión de a 4 KB');
}

// --- Juntar la descarga sin copiarla dos veces -----------------------------------
{
  const flujo = (partes: number[][]) => new ReadableStream<Uint8Array>({
    start(c) { for (const p of partes) c.enqueue(new Uint8Array(p)); c.close(); },
  });
  assert.deepEqual([...await juntarCuerpo(flujo([[1, 2], [3], [4, 5]]), 5)], [1, 2, 3, 4, 5], 'con el tamaño anunciado');
  assert.deepEqual([...await juntarCuerpo(flujo([[1, 2], [3]]), 0)], [1, 2, 3], 'sin tamaño anunciado');
  assert.equal((await juntarCuerpo(flujo([[1, 2]]), 5)).length, 2, 'llegó menos de lo anunciado: devuelve lo que llegó (bajar() lo rechaza)');
  await assert.rejects(() => juntarCuerpo(flujo([[1, 2], [3, 4]]), 3), /más bytes de los anunciados/);
  await assert.rejects(() => juntarCuerpo(flujo([[1]]), 11, 10), /máximo es 10: no se baja/, 'anunciado más grande que el máximo: ni se lee');
  await assert.rejects(() => juntarCuerpo(flujo([[1, 2, 3], [4, 5, 6]]), 0, 5), /máximo es 5/, 'sin tamaño anunciado y más grande que el máximo');
  assert.equal(MAX_ZIP_BYTES, 60 * 1024 * 1024);

  // Compresión de transporte: content-length es el tamaño comprimido y fetch entrega el cuerpo descomprimido.
  assert.deepEqual([...await juntarCuerpo(flujo([[1, 2], [3, 4]]), 3, MAX_ZIP_BYTES, 'gzip')], [1, 2, 3, 4],
    'vino con gzip: el tamaño anunciado no cuenta y llega entero');
  assert.deepEqual([...await juntarCuerpo(flujo([[1]]), 11, 10, 'br')], [1], 'vino comprimido: un anunciado sobre el máximo no lo corta de entrada');
  await assert.rejects(() => juntarCuerpo(flujo([[1, 2, 3], [4, 5, 6]]), 2, 5, 'gzip'), /máximo es 5/, 'vino comprimido: sigue el tope de 60 MB');
  await assert.rejects(() => juntarCuerpo(flujo([[1, 2], [3, 4]]), 3, MAX_ZIP_BYTES, 'identity'), /más bytes de los anunciados/,
    '«identity» no es compresión: el tamaño anunciado cuenta');
  assert.equal(transporteComprimido(null), false);
  assert.equal(transporteComprimido(''), false);
  assert.equal(transporteComprimido(' Identity '), false);
  assert.equal(transporteComprimido('gzip'), true);
  assert.equal(transporteComprimido('identity, gzip'), true);
  assert.equal(largoAnunciado('23000000', null), 23_000_000);
  assert.equal(largoAnunciado('23000000', 'identity'), 23_000_000);
  assert.equal(largoAnunciado('23000000', 'gzip'), 0, 'comprimido: desconocido');
  assert.equal(largoAnunciado(null, null), 0);
  assert.equal(largoAnunciado('abc', null), 0);
  assert.equal(largoAnunciado('-5', null), 0);
}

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
  cv.setUint32(0, 0x02014b50, true); cv.setUint16(10, 8, true); cv.setUint32(16, crc32(datos), true);
  cv.setUint32(20, comp.length, true); cv.setUint32(24, datos.length, true);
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

// Un DBF más grande que los trozos (unos 2 MB): leer y validar lo recorren entero y no tocan el ZIP.
const muchas: string[][] = [];
for (let i = 0; i < 40_000; i++) muchas.push(['262', '26', String(100000 + (i % 900000)), String(i % 50), i % 7 === 0 ? '1208100000' : '9999999999', String(i), '1']);
const zGrande = zip('ma23291126.DBF', dbf(muchas));
const shaGrande = await sha256Hex(zGrande);
let filasGrande = 0;
const rGrande = await leerZip(zGrande, { subpartidas: new Set(['1208100000']), aduanas: new Set(['*']) }, async (f) => { filasGrande += f.length; }, 300);
assert.equal(rGrande.lineas, 40_000, 'lee todas las líneas de un DBF de varios trozos');
assert.equal(filasGrande, Math.ceil(40_000 / 7));
assert.equal((await validarZip(zGrande, { semana: '23291126', archivo: 'ma23291126.zip', tipo: 'ma' })).tamano > TROZO_ZIP * 100, true);
assert.equal(await sha256Hex(zGrande), shaGrande, 'leer y validar no cambian el ZIP (se sube después tal cual)');

// --- Validar el ZIP antes de subirlo ---------------------------------------------
assert.equal(crc32(new TextEncoder().encode('123456789')), 0xcbf43926, 'CRC-32 estándar');
const otroCrc = crc32(new TextEncoder().encode('6789'), crc32(new TextEncoder().encode('12345')));
assert.equal(otroCrc, 0xcbf43926, 'CRC-32 por trozos');
const aMa = { semana: '23291126', archivo: 'ma23291126.zip', tipo: 'ma' as const };
const aMb = { semana: '23291126', archivo: 'mb23291126.zip', tipo: 'mb' as const };
const ent = await validarZip(z, aMa);
assert.equal(ent.nombre, 'ma23291126.DBF', 'el ZIP correcto pasa (estructura, tamaño y CRC-32)');
await assert.rejects(() => validarZip(z, aMb), /no es el ZIP esperado: trae «ma23291126.DBF» en vez del DBF mb/, 'otro archivo (ma en lugar de mb)');
const sinFirma = z.slice(); sinFirma[0] = 0x3c; // «<» como una página de error HTML
await assert.rejects(() => validarZip(sinFirma, aMa), /firma PK/, 'sin la firma PK');
await assert.rejects(() => validarZip(new TextEncoder().encode('<html>Servicio no disponible</html>'.repeat(5)), aMa), /no es el ZIP esperado/, 'una página de error');
await assert.rejects(() => validarZip(z.subarray(0, z.length - 30), aMa), /no es el ZIP esperado/, 'cortado al final');
const cortado = new Uint8Array(z.length - 100); cortado.set(z.subarray(0, 30 + 14)); cortado.set(z.subarray(z.length - (z.length - 100 - 44)), 44);
await assert.rejects(() => validarZip(cortado, aMa), /no es el ZIP esperado/, 'le faltan datos en el medio');
const malCrc = z.slice();
{
  const dv = new DataView(malCrc.buffer);
  const cd = dv.getUint32(malCrc.length - 22 + 16, true);
  dv.setUint32(cd + 16, (dv.getUint32(cd + 16, true) ^ 1) >>> 0, true);
}
assert.doesNotThrow(() => estructuraZip(malCrc, aMa), 'la estructura sola no ve el CRC');
await assert.rejects(() => validarZip(malCrc, aMa), /CRC-32 no coincide/, 'CRC-32 distinto');
const malTamano = z.slice();
{
  const dv = new DataView(malTamano.buffer);
  const cd = dv.getUint32(malTamano.length - 22 + 16, true);
  dv.setUint32(cd + 24, dv.getUint32(cd + 24, true) + 5, true);
}
await assert.rejects(() => validarZip(malTamano, aMa), /mide \d+ bytes y el índice dice/, 'tamaño distinto');
const datosRotos = z.slice();
for (let i = 60; i < 400; i++) datosRotos[i] = 0xff;
await assert.rejects(() => validarZip(datosRotos, aMa), /no es el ZIP esperado/, 'datos comprimidos dañados');

// --- Tiempo: pg_net corta a los 150 s --------------------------------------------
assert.equal(quedaTiempo(0), true);
assert.equal(quedaTiempo(90_000), true, 'a los 90 s todavía entra un archivo (50 s + 10 s de cierre)');
assert.equal(quedaTiempo(90_001), false, 'pasados los 90 s no se empieza otro archivo');
assert.equal(quedaTiempo(100_000), false, 'el tope anterior (100 s) ya no alcanza');
assert.equal(msParaBajar(0), 120_000);
assert.equal(msParaBajar(80_000), 60_000, 'la bajada no pasa el límite');
assert.equal(msParaBajar(145_000), 1_000);

// --- Errores del almacenamiento y de la migración --------------------------------
assert.equal(yaExiste({ statusCode: '409', message: 'The resource already exists' }), true);
assert.equal(yaExiste({ message: 'Duplicate' }), true);
assert.equal(yaExiste({ status: 409 }), true);
assert.equal(yaExiste({ statusCode: '413', message: 'Payload too large' }), false);
assert.equal(yaExiste(null), false);
assert.equal(faltaMigracion({ code: 'PGRST205', message: "Could not find the table 'public.mercado_crudos' in the schema cache" }), true);
assert.equal(faltaMigracion({ code: '42P01', message: 'relation "public.mercado_crudos" does not exist' }), true);
assert.equal(faltaMigracion({ code: 'PGRST202', message: 'Could not find the function public.mercado_crudo_barrido_estado' }), true);
assert.equal(faltaMigracion({ code: '57014', message: 'canceling statement due to statement timeout' }), false);

// --- Fallos por archivo: tras 3 ya no se reintenta solo ---------------------------
const fallos: Fallos = {};
assert.equal(intentable('ma09151126.zip', fallos, 3), true);
assert.equal(anotarFallo(fallos, 'MA09151126.zip'), 1, 'sin respuesta de la base, suma uno');
assert.equal(anotarFallo(fallos, 'ma09151126.zip'), 2);
assert.equal(intentable('ma09151126.zip', fallos, 3), true, 'con 2 fallos todavía se intenta');
assert.equal(anotarFallo(fallos, 'ma09151126.zip', 3), 3, 'manda el conteo de la base');
assert.equal(intentable('ma09151126.zip', fallos, 3), false, 'con 3 fallos ya no');
assert.equal(anotarFallo(fallos, 'mb09151126.zip', 7), 7);
assert.deepEqual(pendientesCrudo(visibles, [], fallos, 3).map((a) => a.archivo), ['ma16221126.zip', 'mb16221126.zip'],
  'el barrido deja fuera los archivos que fallaron demasiado');
assert.deepEqual(pendientesCrudo(visibles, guardados, fallos, 3).map((a) => a.archivo), ['ma16221126.zip']);
assert.deepEqual(pendientesCrudo(visibles, guardados, fallos, 10).map((a) => a.archivo), ['mb09151126.zip', 'ma16221126.zip'], 'el tope se puede ajustar');

// --- Barrido: a lo más un crudo por llamada, y no siempre el mismo ---------------
assert.equal(CRUDOS_BARRIDO_POR_LLAMADA, 1);
assert.equal(TURNO_BARRIDO_MS, 600_000);
{
  const t = Date.parse('2026-12-15T12:00:00Z');
  const nombres = (x: Archivo[]) => x.map((a) => a.archivo);
  const uno = turnoBarrido(visibles, [], {}, 3, new Set(), 1, t);
  assert.equal(uno.length, 1, 'uno por llamada');
  assert.ok(visibles.some((a) => a.archivo === uno[0].archivo));
  assert.deepEqual(turnoBarrido(visibles, [], {}, 3, new Set(), 1, t + TURNO_BARRIDO_MS - 1 - (t % TURNO_BARRIDO_MS)), uno,
    'dentro del mismo turno de 10 minutos toma el mismo archivo');
  // Turnos seguidos (la tarea del primer barrido, cada 10 min) recorren todos los archivos pendientes.
  const vistos = new Set<string>();
  for (let k = 0; k < 40; k++) vistos.add(turnoBarrido(visibles, [], {}, 3, new Set(), 1, t + k * TURNO_BARRIDO_MS)[0].archivo);
  assert.equal(vistos.size, visibles.length, 'en turnos seguidos pasa por todos: un archivo que mata la función no traba a los demás');
  // Las llamadas del martes van cada 2 horas (12 turnos): también cambian de archivo, con 2, 3, 4 o 6 pendientes.
  for (const n of [2, 3, 4, 6]) {
    const lista = Array.from({ length: n }, (_, i) => ({ semana: '23291126', archivo: `ma${i}.zip`, tipo: 'ma' as const }));
    const cadaDosHoras = new Set<string>();
    for (let k = 0; k < 24; k++) cadaDosHoras.add(turnoBarrido(lista, [], {}, 3, new Set(), 1, t + k * 12 * TURNO_BARRIDO_MS)[0].archivo);
    assert.equal(cadaDosHoras.size, n, `cada 2 horas también pasa por todos (${n} pendientes)`);
  }
  assert.ok(!nombres(turnoBarrido(visibles, [], {}, 3, new Set(['ma09151126.zip']), 1, t)).includes('ma09151126.zip'),
    'no repite el que la lectura de esta llamada ya intentó');
  for (let k = 0; k < 12; k++) {
    assert.deepEqual(nombres(turnoBarrido(visibles, guardados, fallos, 3, new Set(), 1, t + k * TURNO_BARRIDO_MS)), ['ma16221126.zip'],
      'deja fuera los guardados y los que fallaron demasiado');
    assert.deepEqual(nombres(turnoBarrido(visibles, [], {}, 3, new Set(['ma09151126.zip', 'mb09151126.zip', 'ma16221126.zip']), 1, t + k * TURNO_BARRIDO_MS)),
      ['mb16221126.zip'], 'si queda uno solo, toma ese');
  }
  const dos = nombres(turnoBarrido(visibles, [], {}, 3, new Set(), 2, t));
  assert.equal(dos.length, 2, 'el cupo se puede ajustar');
  assert.equal(new Set(dos).size, 2, 'sin repetir');
  assert.equal(turnoBarrido(visibles, [], {}, 3, new Set(), 9, t).length, visibles.length, 'un cupo mayor que lo pendiente: todos, una vez');
  assert.deepEqual(turnoBarrido(visibles, [], {}, 3, new Set(), 0, t), [], 'cupo 0: nada');
  assert.deepEqual(turnoBarrido(visibles, visibles.map((a) => ({ archivo: a.archivo, sha256: '00'.repeat(32) })), {}, 3, new Set(), 1, t), [], 'nada que guardar');
  assert.equal(turnoBarrido(visibles, [], {}, 3, new Set()).length, 1, 'sin hora indicada usa la de ahora');
}

// --- Memoria: después del primer ZIP de la llamada, otro solo si la memoria no creció demasiado ---
const MB = 1024 * 1024;
assert.equal(MARGEN_MEMORIA_BYTES, 64 * MB);
assert.equal(MAX_MEMORIA_EN_USO_BYTES, 96 * MB);
assert.equal(memoriaAlcanza({ usado: 500 * MB, alEmpezar: 10 * MB, zipsEnLaLlamada: 0 }), true, 'el primer ZIP de la llamada siempre se empieza');
assert.equal(memoriaAlcanza({ usado: 70 * MB, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }), true, 'creció 60 MB: entra otro');
assert.equal(memoriaAlcanza({ usado: 74 * MB, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }), true, 'justo en el margen');
assert.equal(memoriaAlcanza({ usado: 74 * MB + 1, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }), false, 'pasó el margen: queda para la siguiente llamada');
assert.equal(memoriaAlcanza({ usado: 100 * MB, alEmpezar: 10 * MB, zipsEnLaLlamada: 2 }), false);
assert.equal(memoriaAlcanza({ usado: null, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }), false, 'sin medida de memoria: un solo ZIP por llamada');
assert.equal(memoriaAlcanza({ usado: 20 * MB, alEmpezar: null, zipsEnLaLlamada: 1 }), false);
assert.equal(memoriaAlcanza({ usado: NaN, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }), false);
assert.equal(memoriaAlcanza({ usado: null, alEmpezar: null, zipsEnLaLlamada: 0 }), true, 'pero el primero sí');
assert.equal(memoriaAlcanza({ usado: 50 * MB, alEmpezar: 10 * MB, zipsEnLaLlamada: 1 }, 32 * MB), false, 'el margen se puede ajustar');
assert.equal(memoriaAlcanza({ usado: 96 * MB, alEmpezar: 40 * MB, zipsEnLaLlamada: 1 }), true, 'creció 56 MB y en total 96 MB: justo entra');
assert.equal(memoriaAlcanza({ usado: 96 * MB + 1, alEmpezar: 40 * MB, zipsEnLaLlamada: 1 }), false,
  'creció menos de 64 MB pero en total pasa de 96 MB: queda para la siguiente llamada');
assert.equal(memoriaAlcanza({ usado: 120 * MB, alEmpezar: 110 * MB, zipsEnLaLlamada: 1 }), false, 'empezó con mucha memoria: no suma otro ZIP');
assert.equal(memoriaAlcanza({ usado: 300 * MB, alEmpezar: 290 * MB, zipsEnLaLlamada: 0 }), true, 'el primero sí, aunque haya mucha memoria en uso');
assert.equal(memoriaAlcanza({ usado: 100 * MB, alEmpezar: 40 * MB, zipsEnLaLlamada: 1 }, MARGEN_MEMORIA_BYTES, 128 * MB), true, 'el tope se puede ajustar');

// --- ¿Borrar la tarea temporal del barrido? --------------------------------------
const ahora = new Date('2026-12-14T12:00:00Z');
assert.equal(borrarTareaBarrido({ pendientes: 0, hasta: '2026-12-15T12:00:00Z', ahora }), true, 'no queda nada que intentar');
assert.equal(borrarTareaBarrido({ pendientes: 3, hasta: '2026-12-15T12:00:00Z', ahora }), false, 'quedan archivos y hay plazo');
assert.equal(borrarTareaBarrido({ pendientes: 3, hasta: '2026-12-14T12:00:00Z', ahora }), true, 'pasaron las 48 h');
assert.equal(borrarTareaBarrido({ pendientes: 3, hasta: '2026-12-14T11:00:00+00:00', ahora }), true);
assert.equal(borrarTareaBarrido({ pendientes: null, hasta: '2026-12-13T12:00:00Z', ahora }), true, 'sin poder leer Aduanet, decide el plazo');
assert.equal(borrarTareaBarrido({ pendientes: null, hasta: '2026-12-15T12:00:00Z', ahora }), false);
assert.equal(borrarTareaBarrido({ pendientes: 3, hasta: null, ahora }), false, 'sin plazo anotado solo cuenta lo pendiente');
assert.equal(borrarTareaBarrido({ pendientes: 3, hasta: 'no es fecha', ahora }), false);

// --- ¿Quién puede reprocesar? ----------------------------------------------------
assert.deepEqual(pedidoReprocesar('tarea', 5), { estado: 403, error: 'Reprocesar lo pide un administrador o la clave de servicio.' },
  'la clave de la tarea programada no puede reprocesar');
assert.deepEqual(pedidoReprocesar('servicio', 5), { id: 5 });
assert.deepEqual(pedidoReprocesar('administrador', '12'), { id: 12 });
for (const malo of [0, -1, 1.5, 'abc', '', null, true, '1e3', Number.MAX_SAFE_INTEGER + 2]) {
  assert.equal((pedidoReprocesar('administrador', malo) as { estado?: number }).estado, 400, `id inválido: ${String(malo)}`);
}
assert.equal((pedidoReprocesar('tarea', 'abc') as { estado?: number }).estado, 403, 'la tarea recibe 403 aunque el id sea inválido');

console.log('✔ crudos de la SUNAT: todas las pruebas pasaron');
