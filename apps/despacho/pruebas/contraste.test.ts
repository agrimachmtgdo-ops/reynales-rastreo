import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// C3 · Los colores de texto, bordes de campos y anillo de foco del panel cumplen el contraste mínimo (WCAG AA).
const css = readFileSync(new URL('../src/app/globals.css', import.meta.url), 'utf8');
const variable = (nombre: string) => {
  const m = css.match(new RegExp(`--${nombre}:\\s*(#[0-9a-fA-F]{6})`));
  assert.ok(m, `falta la variable --${nombre}`);
  return m![1]!;
};
const luminancia = (hex: string) => {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r! + 0.7152 * g! + 0.0722 * b!;
};
const contraste = (a: string, b: string) => {
  const [x, y] = [luminancia(a), luminancia(b)].sort((p, q) => q - p);
  return (x! + 0.05) / (y! + 0.05);
};
const BLANCO = '#ffffff';
const CREMA = variable('crema');

test('texto: 4,5 a 1 sobre blanco y sobre crema', () => {
  for (const v of ['tinta', 'cafe', 'gris', 'ambar', 'rojo', 'verde-oscuro', 'placeholder']) {
    for (const fondo of [BLANCO, CREMA]) {
      assert.ok(contraste(variable(v), fondo) >= 4.5, `--${v} sobre ${fondo}: ${contraste(variable(v), fondo).toFixed(2)}`);
    }
  }
});

test('texto blanco sobre el verde de botones y pestaña activa de Reportes: 4,5 a 1', () => {
  assert.ok(contraste(BLANCO, variable('verde-oscuro')) >= 4.5);
  assert.match(css, /\.grupos-reportes a\.activo \{ background: var\(--verde-oscuro\)/);
});

test('bordes de campos y anillo de foco: 3 a 1', () => {
  for (const v of ['borde-control', 'foco']) {
    for (const fondo of [BLANCO, CREMA]) {
      assert.ok(contraste(variable(v), fondo) >= 3, `--${v} sobre ${fondo}: ${contraste(variable(v), fondo).toFixed(2)}`);
    }
  }
});

test('ningún anillo de foco usa el dorado claro (2 a 1)', () => {
  assert.doesNotMatch(css, /outline:\s*\d+px\s+solid\s+(var\(--dorado|#e2a900)/i);
});
