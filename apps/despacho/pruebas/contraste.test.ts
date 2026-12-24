import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// C3 · Los colores de texto, bordes de campos y anillo de foco del panel cumplen el contraste mínimo (WCAG AA).
// Las hojas escriben var(--c-rol, color original); aquí se mide el original. Los pares de Yacuiba se miden en temaYacuiba.test.ts.
const leerCss = (ruta: string) => readFileSync(new URL(ruta, import.meta.url), 'utf8').replace(/var\(--c-[\w-]+, (#[0-9a-fA-F]{3,6})\)/g, '$1');
const css = leerCss('../src/app/globals.css');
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
  for (const v of ['tinta', 'cafe', 'gris', 'ambar', 'rojo', 'verde-oscuro', 'placeholder', 'aviso-texto']) {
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

test('la regla general de campos usa --borde-control (no el borde claro de 1,65 a 1)', () => {
  assert.match(css, /^input, select, textarea \{ border-color: var\(--borde-control\)/m);
  assert.doesNotMatch(css, /^input, select, textarea \{[^}]*border-color: var\(--borde-fuerte\)/m);
});

test('foco de campos: anillo de 2 px en --foco, sin el sombreado tenue de 1,4 a 1', () => {
  assert.match(css, /input:focus, select:focus, textarea:focus \{[^}]*outline: 2px solid var\(--foco\)/);
  assert.doesNotMatch(css, /box-shadow: 0 0 0 3px rgba\(154, 114, 0, \.3\)/);
});

test('textos que estaban en verde o dorado claro pasan a colores con contraste', () => {
  assert.match(css, /\.aviso-ok \{ color: var\(--verde-oscuro\)/);
  assert.match(css, /\.cerrar-precio summary \{[^}]*color: var\(--verde-oscuro\)/);
  assert.match(css, /\.volver-arriba \{[^}]*color: var\(--verde-oscuro\)/);
  assert.match(css, /\.wa-rm-push span \{[^}]*color: var\(--cafe\)/);
});

test('los avisos usan --aviso-texto en lugar de dorados sueltos', () => {
  assert.doesNotMatch(css, /(?<![-\w])color:\s*#(8b6[0-9a-f]{3}|8a6[0-9a-f]{3}|7a5[0-9a-f]{3})\b/i);
});

// Tablero en vivo v4 (revisión 12-dic-2026): paleta reducida en su propio archivo.
const cssTablero = leerCss('../src/componentes/tableroEnVivo.css');
const colorTablero = (nombre: string) => {
  const m = cssTablero.match(new RegExp(`--tv-${nombre}:\\s*(#[0-9a-fA-F]{6})`));
  assert.ok(m, `falta --tv-${nombre}`);
  return m![1]!;
};

test('tablero: textos de estado y secundarios con 4,5 a 1 sobre blanco y crema', () => {
  for (const v of ['tinta', 'cafe', 'gris', 'rojo', 'verde-texto']) {
    for (const fondo of [BLANCO, colorTablero('crema')]) {
      assert.ok(contraste(colorTablero(v), fondo) >= 4.5, `--tv-${v} sobre ${fondo}: ${contraste(colorTablero(v), fondo).toFixed(2)}`);
    }
  }
});

test('tablero: texto blanco sobre los botones (rojo, verde, café y filtro activo) con 4,5 a 1', () => {
  for (const v of ['rojo', 'verde-texto', 'cafe', 'tinta']) {
    assert.ok(contraste(BLANCO, colorTablero(v)) >= 4.5, `blanco sobre --tv-${v}`);
  }
});

test('tablero: foco y selección con 3 a 1, también junto al rojo', () => {
  assert.match(cssTablero, /\.tablero-vivo :focus-visible \{ outline: 2px solid var\(--tv-tinta\)/);
  assert.match(cssTablero, /\.tv-camion\.abierto \{ box-shadow: inset 0 0 0 2px var\(--tv-cafe\)/);
  for (const fondo of [BLANCO, colorTablero('crema')]) {
    assert.ok(contraste(colorTablero('tinta'), fondo) >= 3);
    assert.ok(contraste(colorTablero('cafe'), fondo) >= 3);
  }
  // El anillo va separado 2 px del botón rojo: se ve sobre el fondo de la página, no sobre el rojo.
  assert.match(cssTablero, /outline-offset: 2px/);
  assert.doesNotMatch(cssTablero, /outline:[^;]*(#e2a900|--tv-oro)/);
});

test('tablero: solo los colores de la paleta y 5 tamaños de letra', () => {
  const hex = new Set((cssTablero.match(/#[0-9a-fA-F]{6}\b/g) ?? []).map((h) => h.toLowerCase()));
  const paleta = ['#00963f', '#007a33', '#e2a900', '#9c7400', '#a3261a', '#f6f1ec', '#e9ddd2', '#5a371b', '#3a2311', '#ffffff', '#6b5d52',
    '#8a7a66', /* respaldo de --borde-control (C3) */ '#1a73e8' /* muestra de la ruta de Google en la leyenda */];
  for (const h of hex) assert.ok(paleta.includes(h), `color fuera de la paleta: ${h}`);
  const tamanos = new Set((cssTablero.match(/font-size:\s*(\d+)px/g) ?? []).map((t) => Number(t.replace(/\D/g, ''))));
  for (const t of tamanos) assert.ok([12, 14, 16, 20, 24].includes(t), `tamaño de letra fuera de la escala: ${t}`);
});
