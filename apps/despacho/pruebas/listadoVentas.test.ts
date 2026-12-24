import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { esFiltroEstado, estadoCobro, estadoComercial, estadoSalida, filtrarNotas, indicadoresNotas, type FiltroNotas, type NotaLista } from '../src/lib/ventaLocal.ts';

const nota = (x: Partial<NotaLista>): NotaLista => ({ codigo: 'NV-A-000001', unidad_id: 'a', fecha: '2026-12-20', cliente: 'Cliente Uno', vendedor: 'Vendedora Ñandú', factura_numero: null, estado: 'salio', forma_pago: 'contado', sacos: 10, total: 2000, saldo: 0, ...x });
const TODO: FiltroNotas = { texto: '', unidad: '', periodo: 'todas', estado: '' };
const HOY = '2026-12-23';

test('la salida de planta no se lee como cobro', () => {
  assert.equal(estadoCobro(nota({ saldo: null })).texto, 'Sin dato');
  assert.equal(estadoCobro(nota({ saldo: 2000, forma_pago: 'credito' })).texto, 'Por cobrar');
  assert.equal(estadoCobro(nota({ saldo: 500, forma_pago: 'credito' })).texto, 'Con saldo');
  assert.equal(estadoCobro(nota({ saldo: 0, forma_pago: 'credito' })).texto, 'Sin saldo');
  assert.equal(estadoCobro(nota({ saldo: 0 })).texto, 'Cobrada');
  assert.equal(estadoSalida(nota({ saldo: 2000 })).texto, 'Salió');
});
test('los tres estados son independientes en cada paso de la nota', () => {
  const ver = (x: Partial<NotaLista>) => { const n = nota(x); return [estadoComercial(n).texto, estadoCobro(n).texto, estadoSalida(n).texto]; };
  assert.deepEqual(ver({ estado: 'por_aprobar', saldo: null }), ['Por aprobar', 'En espera', 'Sin cargar']);
  assert.deepEqual(ver({ estado: 'por_cobrar', saldo: null }), ['Vigente', 'Por cobrar', 'Sin cargar']);
  assert.deepEqual(ver({ estado: 'lista', saldo: 0 }), ['Vigente', 'Cobrada', 'Por cargar']);
  assert.deepEqual(ver({ estado: 'cargada', saldo: 2000, forma_pago: 'credito' }), ['Vigente', 'Por cobrar', 'Cargada']);
  assert.deepEqual(ver({ estado: 'anulada' }), ['Anulada', 'No aplica', 'No aplica']);
  assert.deepEqual(ver({ estado: 'rechazada', saldo: null }), ['Rechazada', 'No aplica', 'No aplica']);
});
test('indicadores: anuladas y rechazadas no suman; a granel suma importe sin sacos', () => {
  const t = indicadoresNotas([nota({}), nota({ estado: 'anulada', sacos: 99, total: 9999 }), nota({ estado: 'rechazada', sacos: 5, total: 50 }), nota({ sacos: 0, total: 300.5, estado: 'lista' })]);
  assert.deepEqual(t, { notas: 4, sinEfecto: 2, importe: 2300.5, sacos: 10, aGranel: 1, conSalida: 1 });
});
test('búsqueda por nota, cliente, vendedor y factura, sin acentos y por palabras', () => {
  const l = [nota({}), nota({ codigo: 'NV-A-000002', cliente: 'Avícola Dos', vendedor: null, factura_numero: '7788' }), nota({ codigo: 'NV-A-000003', cliente: 'Tres', factura_numero: 'SIN FACTURA' })];
  const hallar = (texto: string) => filtrarNotas(l, { ...TODO, texto }, HOY).map((n) => n.codigo.slice(-1)).join('');
  assert.equal(hallar('000002'), '2'); assert.equal(hallar('avicola'), '2'); assert.equal(hallar('nandu'), '13'); assert.equal(hallar('7788'), '2');
  assert.equal(hallar('dos avícola'), '2'); assert.equal(hallar('sin factura'), ''); assert.equal(hallar('  '), '123');
});
test('filtros por planta, periodo y estado', () => {
  const l = [nota({ fecha: HOY, estado: 'por_cobrar', saldo: null }), nota({ fecha: '2026-12-16' }), nota({ fecha: '2026-12-15', unidad_id: 'b' }), nota({ fecha: '2026-10-01', estado: 'lista' }), nota({ fecha: HOY, estado: 'anulada' })];
  const cuantas = (f: Partial<FiltroNotas>) => filtrarNotas(l, { ...TODO, ...f }, HOY).length;
  assert.equal(cuantas({ periodo: 'hoy' }), 2); assert.equal(cuantas({ periodo: 'semana' }), 3); assert.equal(cuantas({}), 4);
  assert.equal(cuantas({ periodo: 'abiertas' }), 2, 'las abiertas no dependen de la fecha');
  assert.equal(cuantas({ unidad: 'b' }), 1); assert.equal(cuantas({ estado: 'cobro:por_cobrar' }), 1); assert.equal(cuantas({ estado: 'salida:salio' }), 2); assert.equal(cuantas({ estado: 'comercial:anulada' }), 1);
  assert.ok(esFiltroEstado('cobro:cobrada')); assert.ok(!esFiltroEstado('cobro:inventado'));
});

const css = readFileSync(new URL('../src/componentes/listado/listado.css', import.meta.url), 'utf8');
const v = (n: string) => { const m = css.match(new RegExp(`--ls-${n}: (#[0-9a-f]{6})`)); assert.ok(m, n); return m![1]!; };
const luz = (hex: string) => { const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)); return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!; };
const contraste = (a: string, b: string) => { const [x, y] = [luz(a), luz(b)].sort((p, q) => q - p); return (x! + 0.05) / (y! + 0.05); };
test('contraste de textos, etiquetas, bordes de campos y foco', () => {
  for (const f of ['#ffffff', v('palido'), v('cabeza')]) for (const t of ['tinta', 'suave', 'verde', 'verde-o']) assert.ok(contraste(v(t), f) >= 4.5, `${t} sobre ${f}`);
  for (const [, tono, fondo, texto] of css.matchAll(/\.ls-etiqueta\.(\w+) \{ background: (#\w{6}); color: (#\w{6})/g)) assert.ok(contraste(fondo!, texto!) >= 4.5, tono);
  for (const t of ['control', 'foco']) assert.ok(contraste(v(t), '#ffffff') >= 3, t);
});
test('la línea gráfica solo alcanza a las pantallas que la adoptan', () => {
  for (const l of css.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').filter((x) => /^\s*\.[\w-]/.test(x))) assert.match(l, /\.ls\b/, l);
});
