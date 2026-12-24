import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { modulosPara, pantallasPara } from '../src/lib/menu.ts';
import { conLateralVerde, TRAZO_MODULO, TRAZO_PANTALLA } from '../src/lib/menuLateral.ts';
import { permisosDe } from '../src/lib/perfiles.ts';

const css = readFileSync(new URL('../src/componentes/lateralYacuiba.css', import.meta.url), 'utf8');
const marco = readFileSync(new URL('../src/componentes/MarcoPanel.tsx', import.meta.url), 'utf8');
const admin = permisosDe(['administrador'], [], 'gerente_general');

test('solo la planta de Yacuiba usa el menú verde', () => {
  for (const c of ['Yacuiba', 'Yacuiba, Tarija', ' yacuiba ']) assert.equal(conLateralVerde(c), true, c);
  for (const c of ['Monteagudo', 'Monteagudo, Chuquisaca', 'Santa Cruz', '', null, undefined]) assert.equal(conLateralVerde(c), false, String(c));
});
test('paleta común de Yacuiba con densidad táctil independiente', () => {
  assert.match(marco, /verde = !MENU_ANTERIOR && conLateralVerde\(planta\)/);
  assert.ok(marco.includes("tactil ? '' : ' compacto'"));
  assert.ok(marco.includes("verde ? ' ry-tema' : ''"));
  assert.match(css, /@media screen and \(min-width: 901px\)/);
  // Toda regla del menú verde lleva .ry-nav: no alcanza a la barra inferior ni a la hoja «Más».
  for (const linea of css.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').filter((l) => /^\s*\.[\w-]/.test(l))) assert.match(linea, /\.ry-nav/, linea);
});
test('cada módulo y cada pantalla de un mismo módulo tiene un ícono distinto', () => {
  const modulos = modulosPara(admin);
  const repetidos = (l: string[]) => l.filter((x, i) => l.indexOf(x) !== i);
  assert.deepEqual(repetidos(modulos.map((g) => TRAZO_MODULO[g.titulo] ?? g.icono!)), []);
  for (const g of modulos) assert.deepEqual(repetidos(g.enlaces.map((e) => TRAZO_PANTALLA[e.href] ?? e.icono)), [], g.titulo);
});
test('los íconos corresponden a módulos y pantallas que existen', () => {
  const titulos = modulosPara(admin).map((g) => g.titulo);
  const rutas = new Set(pantallasPara(admin).flatMap((g) => g.enlaces.map((e) => e.href)));
  for (const t of Object.keys(TRAZO_MODULO)) assert.ok(titulos.includes(t), t);
  for (const r of Object.keys(TRAZO_PANTALLA)) assert.ok(rutas.has(r), r);
});

const v = (n: string) => { const m = css.match(new RegExp(`--rn-${n}: (#[0-9a-f]{6})`)); assert.ok(m, n); return m![1]!; };
const luz = (hex: string) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255).map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
};
const contraste = (a: string, b: string) => { const [x, y] = [luz(a), luz(b)].sort((p, q) => q - p); return (x! + 0.05) / (y! + 0.05); };
test('contraste: textos 4,5 a 1; íconos, bordes y foco 3 a 1', () => {
  for (const f of ['fondo-1', 'fondo-2', 'fondo-3']) {
    for (const t of ['tinta', 'suave', 'oro']) assert.ok(contraste(v(t), v(f)) >= 4.5, `${t} sobre ${f}`);
    for (const t of ['icono', 'borde']) assert.ok(contraste(v(t), v(f)) >= 3, `${t} sobre ${f}`);
  }
  assert.ok(contraste('#ffffff', v('abierto')) >= 4.5);
  assert.ok(contraste(v('oro'), v('abierto')) >= 3);
  assert.ok(contraste(v('activo-tinta'), v('activo')) >= 4.5);
});
