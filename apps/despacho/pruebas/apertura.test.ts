import assert from 'node:assert/strict';
import { test } from 'node:test';
import { HOJAS, leerPlantilla, plantilla, type FilaSistema } from '../src/lib/apertura.ts';

const SISTEMA: FilaSistema[] = [
  { rubro: 'bancos', moneda: 'BOB', cuenta: 'Banco Uno · 1234', nit: null, nombre: null, documento: 'Saldo', fecha: '2026-12-31', vence: null, banco: null, saldo: 1000 },
  { rubro: 'por_cobrar', moneda: 'USD', cuenta: null, nit: '0012', nombre: 'Cliente Ficticio', documento: '0045', fecha: '2026-11-05', vence: '2026-12-05', banco: null, saldo: 70 },
];
const libro = () => plantilla(SISTEMA, { planta: 'Planta Uno', corte: '2026-12-31' }).map((h) => ({ sheet: h.nombre, data: [...h.titulo.map((t) => [t]), [], h.encabezado, ...h.filas] as (string | number | null)[][] }));
const hoja = (l: ReturnType<typeof libro>, n: string) => l.find((x) => x.sheet === n)!.data;
const poner = (d: (string | number | null)[][], fila: number, titulo: string, v: string | number) => { const c = d.find((f) => f.includes('Moneda'))!; d[fila]![c.indexOf(titulo)] = v; };

test('la plantilla trae las ocho hojas y lo que ya está en el sistema, sin importe', () => {
  const l = libro();
  assert.deepEqual(l.map((h) => h.sheet), ['Instrucciones', ...HOJAS.map((h) => h.hoja)]);
  const f = hoja(l, 'Por cobrar').at(-1)!;
  assert.deepEqual(f.slice(0, 8), ['0012', 'Cliente Ficticio', '0045', '05/11/2026', '05/12/2026', 'USD', 70, null]);
});

test('la plantilla sin completar no importa nada', () => {
  assert.deepEqual(leerPlantilla(libro()), { filas: [], errores: [], sinImporte: 2 });
});

test('lee importes, ceros a la izquierda y fechas día/mes/año', () => {
  const l = libro(); const d = hoja(l, 'Por cobrar'); const i = d.length - 1;
  poner(d, i, 'Falta cobrar', '1.250,50'); poner(d, i, 'Documento de respaldo', 'Factura'); poner(d, i, 'Responsable', 'Contabilidad');
  const r = leerPlantilla(l);
  assert.deepEqual(r.errores, []);
  assert.deepEqual(r.filas.map((f) => [f.rubro, f.documento, f.nit, f.fecha, f.vence, f.importe, f.moneda]), [['por_cobrar', '0045', '0012', '2026-11-05', '2026-12-05', 1250.5, 'USD']]);
  assert.equal(r.filas[0]!.fila, i + 1);
});

test('un negativo por conciliar se lee con signo o entre paréntesis', () => {
  for (const [v, n] of [['-300', -300], ['(300,25)', -300.25], [-12.5, -12.5], ['−40', -40]] as const) {
    const l = libro(); const d = hoja(l, 'Por conciliar');
    d.push(['Banco Uno', 'CH-1', '30/12/2026', 'Bs', v, 'Talonario', 'Contabilidad', null]);
    const r = leerPlantilla(l);
    assert.deepEqual([r.errores, r.filas[0]!.importe, r.filas[0]!.moneda], [[], n, 'BOB']);
  }
});

test('lo que no se entiende se informa con hoja y fila', () => {
  const l = libro(); const d = hoja(l, 'Por pagar'); const fila = d.length + 1;
  d.push(['12', 'Proveedor', 'F-1', '31/02/2026', null, 'euros', null, 'cien', 'Factura', 'Contabilidad', null]);
  assert.deepEqual(leerPlantilla(l).errores.map((e) => `${e.hoja} ${e.fila - fila}: ${e.mensaje}`), [
    'Por pagar 0: No se entiende la moneda «euros». Use BOB o USD.', 'Por pagar 0: No se entiende la fecha «31/02/2026». Use DD/MM/AAAA.', 'Por pagar 0: No se entiende el importe «cien».']);
});

test('un archivo ajeno o sin columnas se rechaza', () => {
  assert.match(leerPlantilla([{ sheet: 'Hoja1', data: [['a']] }]).errores[0]!.mensaje, /no es la plantilla/);
  const l = libro(); const d = hoja(l, 'Cajas'); const c = d.find((f) => f.includes('Moneda'))!; c[c.indexOf('Efectivo contado')] = 'Otra cosa';
  assert.match(leerPlantilla(l).errores[0]!.mensaje, /Efectivo contado/);
});
