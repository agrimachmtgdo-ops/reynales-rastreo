import assert from 'node:assert/strict';
import { test } from 'node:test';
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
test('estructura de un solo mes: lo de otros meses se cuenta y no se analiza', () => {
  const nov = (n: number, f = '05/11/2026') => fila(n, { fecha: f }); const e = estructura(tabla(nov(1), nov(2, '20/11/2026'), nov(3, 'ayer'), fila(4, { fecha: '01/12/2026', estado: 'ZZ' })), {}, '2026-11');
  assert.deepEqual(e.mes, { mes: '2026-11', filas: 2, de_otros_meses: 1 }); assert.equal(e.filas, 3); assert.equal(e.facturas!.periodo.fechas_ilegibles, 1); assert.deepEqual(e.facturas!.estados, { V: 3 }); assert.match(estructuraEnTexto(e), /Filas con fecha de noviembre de 2026: 2\. De otros meses, que no se analizaron: 1/);
  assert.equal(estructura(tabla(fila(1)), {}, '2026-11').mes!.filas, 0); assert.equal(estructura(tabla(fila(1)), {}).mes, undefined);
});
test('los estados y los hallazgos de la pantalla son los mismos de la base', () => {
  const sql = fs.readFileSync(new URL('../../../supabase/migrations/20280620000100_gd_facturas_lineas.sql', import.meta.url), 'utf8'); const f = sql.slice(sql.indexOf('create function public.gd_sin_comparar('));
  const enBase = new Set([...f.matchAll(/(?:then|else) '([a-z_]+)'/g)].map((x) => x[1]!).filter((x) => !['conciliada', 'redondeo', 'por_revisar'].includes(x))); assert.deepEqual([...enBase].sort(), Object.keys(HALLAZGO_SIN).sort());
});
test('período: un mes completo o una quincena', () => {
  assert.deepEqual([tramoDe('2026-08', 'mes'), tramoDe('2026-08', '1'), tramoDe('2028-02', '2'), tramoDe('2026-13', '1'), tramoDe('', 'mes')], [{ desde: '2026-08-01', hasta: '2026-08-31' }, { desde: '2026-08-01', hasta: '2026-08-15' }, { desde: '2028-02-16', hasta: '2028-02-29' }, null, null]);
});
