import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compararCuf, resumenEnTexto, resumir, type Marca, type Probada } from '../src/lib/gd/lectura/resumen.ts';
import { abrirReporte } from '../src/lib/gd/sin/archivo.ts';
import { estructura, estructuraEnTexto, fechaSin, filasSin, reconocer, separarTexto, type Celda } from '../src/lib/gd/sin/reporte.ts';
import { HALLAZGO_SIN, tramoDe } from '../src/lib/gd/textos.ts';
import { cufFicticio } from './facturasFicticias.ts';
import fs from 'node:fs';

const TITULOS = ['Nº', 'ESPECIFICACIÓN', 'FECHA DE LA FACTURA', 'Nº DE LA FACTURA', 'CÓDIGO DE AUTORIZACIÓN', 'NIT / CI CLIENTE', 'COMPLEMENTO', 'NOMBRE O RAZÓN SOCIAL', 'IMPORTE TOTAL DE LA VENTA', 'IMPORTE ICE', 'ESTADO', 'TIPO DE VENTA'];
const fila = (n: number, m: Partial<Record<'fecha' | 'numero' | 'cuf' | 'importe' | 'estado', Celda>> = {}): Celda[] => { const v = <K extends keyof typeof m>(k: K, d: Celda) => (k in m ? m[k] : d); return [n, 2, v('fecha', '14/06/2026'), v('numero', String(700 + n)), v('cuf', cufFicticio(700 + n)), '2000000700', '', 'Balanceados Inventados S.R.L.', v('importe', '12.345,67'), 0, v('estado', 'V'), 'OTROS']; };
const tabla = (...f: Celda[][]) => [['INDUSTRIA FICTICIA NIT 1000000600'], TITULOS, ...f];

test('reporte del SIN: columnas por su título, en cualquier orden; si falta una o se repite, se dice', () => {
  const t = reconocer(tabla(fila(1)))!; assert.deepEqual([t.titulos, t.faltan, t.repetidas, t.columnas], [1, [], [], { fecha: 2, numero: 3, autorizacion: 4, importe: 8, estado: 10 }]);
  const alreves = tabla(fila(1)).map((f) => [...f].reverse()); assert.equal(filasSin(reconocer(alreves)!).filas[0]!.numero, '701');
  assert.deepEqual(reconocer([TITULOS.filter((x) => x !== 'ESTADO'), fila(1)])!.faltan, ['Estado']); assert.deepEqual(reconocer([[...TITULOS, 'ESTADO'], fila(1)])!.repetidas, ['Estado']); assert.equal(reconocer([fila(1), fila(2)]), null);
});
test('reporte del SIN: fechas, importes, estados y totales', () => {
  for (const [a, b] of [['14/06/2026', '2026-06-14'], ['4/6/2026', '2026-06-04'], ['2026-06-14T10:00', '2026-06-14'], [new Date(Date.UTC(2026, 5, 14)), '2026-06-14'], [46187, '2026-06-14'], ['06/14/2026', '06/14/2026'], ['', ''], ['junio', 'junio']] as [Celda, string][]) assert.equal(fechaSin(a), b);
  const { filas, sin_datos } = filasSin(reconocer(tabla(fila(1), fila(2, { importe: 0.1 + 0.2, estado: '' }), fila(3, { importe: '1.000,00' }), ['', '', '', '', '', '', '', 'TOTAL', '99.999,99']))!);
  assert.deepEqual(filas.map((x) => [x.fila, x.importe, x.estado]), [[3, '12345.67', 'V'], [4, '0.3', ''], [5, '1000', 'V']]); assert.equal(sin_datos, 1); assert.equal(filas[0]!.fecha, '2026-06-14');
  assert.equal(filasSin(reconocer(tabla(fila(1, { importe: 12000 })))!).filas[0]!.importe, '12000');
});
test('texto separado: comillas, saltos dentro de una celda y separador', () => {
  assert.deepEqual(separarTexto('\ufeffa;"b;1";"c ""x"""\r\n1;"dos\nlíneas";3'), { separador: 'punto y coma', filas: [['a', 'b;1', 'c "x"'], ['1', 'dos\nlíneas', '3']] }); assert.equal(separarTexto('a|b|c\n1|2|3').separador, 'barra');
});
test('archivo: se reconoce por su contenido, también en letras de Windows; lo demás se explica', async () => {
  const nada = async () => { throw new Error('x'); }; const f = (b: BlobPart) => new File([b], 'ventas.csv'); const w = Uint8Array.from('CÓDIGO;Nº', (c) => c.charCodeAt(0));
  assert.deepEqual(await abrirReporte(f(w), nada), { filas: [['CÓDIGO', 'Nº']], archivo: { formato: 'texto', separador: 'punto y coma', letras: 'Windows-1252' } });
  await assert.rejects(abrirReporte(f(new Uint8Array([0xd0, 0xcf])), nada), /Guardar como/); await assert.rejects(abrirReporte(f('PK\u0003'), nada), /comprimido/); await assert.rejects(abrirReporte(f(''), nada), /vacío/);
});
test('estructura del archivo: títulos, tipos y conteos, sin un solo dato', () => {
  const e = estructura(tabla(fila(1), fila(2, { fecha: '20/06/2026', estado: 'A' }), fila(3, { estado: 'ZZ' }), fila(4, { estado: 'PEDRO PÉREZ' }), fila(5, { cuf: cufFicticio(705).slice(0, -1), estado: '' })), { formato: 'texto' }); const t = estructuraEnTexto(e) + JSON.stringify(e);
  for (const x of ['1000000600', '2000000700', 'Balanceados', 'FICTICIA', '12.345', '12345', 'A19E23', 'PEDRO', '701', '702', '14/06', '2026']) assert.ok(!t.includes(x), x);
  assert.deepEqual(e.facturas!.estados, { V: 1, A: 1, 'no reconocido «ZZ»': 1, 'no reconocido': 1, 'vacío': 1 }); assert.deepEqual(e.facturas!.cuf.largo_del_final, { 14: 1, 15: 4 }); assert.equal(e.facturas!.periodo.segunda_quincena, 1); assert.equal(e.columnas.length, 12); assert.ok(e.columnas.every((c) => c.en_la_guia));
  // Sin renglón de títulos, el primero es una factura: no se copia nada de él. Un título que parece un dato, tampoco.
  const s = estructuraEnTexto(estructura([fila(1), fila(2)], { formato: 'texto' })); assert.ok(!/Balanceados|2000000700|12\.345|A19E23|70[12]/.test(s)); assert.match(s, /Títulos reconocidos: no/);
  assert.match(estructuraEnTexto(estructura([[...TITULOS, 'CUENTA 2000000700'], fila(1)], {})), /parece un dato/);
});
test('los estados y los hallazgos de la pantalla son los mismos de la base', () => {
  const sql = fs.readFileSync(new URL('../../../supabase/migrations/20280620000100_gd_facturas_lineas.sql', import.meta.url), 'utf8'); const f = sql.slice(sql.indexOf('create function public.gd_sin_comparar('));
  const enBase = new Set([...f.matchAll(/(?:then|else) '([a-z_]+)'/g)].map((x) => x[1]!).filter((x) => !['conciliada', 'redondeo', 'por_revisar'].includes(x))); assert.deepEqual([...enBase].sort(), Object.keys(HALLAZGO_SIN).sort());
});
test('período: un mes completo o una quincena', () => {
  assert.deepEqual([tramoDe('2026-08', 'mes'), tramoDe('2026-08', '1'), tramoDe('2028-02', '2'), tramoDe('2026-13', '1'), tramoDe('', 'mes')], [{ desde: '2026-08-01', hasta: '2026-08-31' }, { desde: '2026-08-01', hasta: '2026-08-15' }, { desde: '2028-02-16', hasta: '2028-02-29' }, null, null]);
});

const K = cufFicticio(74); const probada = (m: Partial<Probada> = {}, marcas: Record<string, Marca> = {}): Probada => ({ formato: 'digital', leida: true, parcial: false, aviso: false, segundos: 1, sector: 1, qr: K, texto: K, final: 15, base: K.length - 15, ...m, marcas: { cuf: 'bien', total: 'bien', ...marcas } });
const veces = (n: number, m?: Partial<Probada>, x?: Record<string, Marca>) => Array.from({ length: n }, () => probada(m, x));
test('resumen de la prueba: solo del conjunto; un grupo de una o dos facturas no se muestra solo', () => {
  assert.equal(resumir(veces(4)), null); const r = resumir([...veces(6), ...veces(1, { formato: 'foto' }), ...veces(1, { formato: 'mixta', sector: 3 })])!;
  assert.deepEqual(r.grupos, { 'digital y otras': 8 }); assert.deepEqual(r.clases, { 'nacionales y otras': 8 }); assert.deepEqual(resumir([...veces(6), ...veces(3, { formato: 'escaneada' })])!.grupos, { digital: 6, escaneada: 3 });
  const t = resumenEnTexto(r, { cuf: 'CUF' }, { Navegador: 'x' }) + JSON.stringify(r); assert.ok(!t.includes(K) && !t.includes(K.slice(-15)) && !t.includes('1000000600'));
});
test('largo del CUF: lo confirman diez facturas con dos lecturas iguales y revisadas; una sola en contra basta para negarlo', () => {
  const regla = (x: Probada[]) => resumir(x)!.cuf.regla_de_15; assert.equal(regla(veces(9)), 'faltan facturas'); assert.equal(regla(veces(10)), 'confirmada'); assert.equal(regla([...veces(12), probada({ final: 16 })]), 'no se cumple');
  assert.equal(regla(veces(12, { texto: '' })), 'faltan facturas'); assert.equal(regla(veces(12, {}, { cuf: 'sin revisar' })), 'faltan facturas'); assert.equal(regla(veces(12, {}, { cuf: 'mal' })), 'faltan facturas'); assert.equal(regla([...veces(10), probada({ final: 14, texto: 'otro' })]), 'confirmada');
});
test('un dato mal leído sin aviso se cuenta aparte', () => {
  assert.equal(resumir([...veces(5), probada({}, { total: 'mal' }), probada({ aviso: true }, { total: 'mal' }), probada({ parcial: true }, { total: 'mal' })])!.errores_sin_aviso, 1);
  assert.deepEqual([compararCuf(K, K), compararCuf(K, K.slice(0, -1)), compararCuf(K.slice(0, -1), K), compararCuf(K, ''), compararCuf('', K), compararCuf('', ''), compararCuf(K, cufFicticio(75))], ['iguales', 'el texto está recortado', 'el QR está recortado', 'solo el QR', 'solo el texto', 'ninguna lectura', 'distintas']);
});
