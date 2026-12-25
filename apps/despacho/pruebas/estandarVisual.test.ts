import test from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

/**
 * Estándar visual (docs/ESTANDAR-VISUAL.md): los colores salen de los roles del tema.
 * Aquí se cuenta cuántos colores escritos a mano tiene cada hoja o pantalla. Lo que ya existía
 * (rojos y ámbares de seguridad, grises, documentos) está anotado en estandarVisual.base.json y
 * solo puede bajar; un archivo nuevo empieza en cero.
 */
const RAIZ = fileURLToPath(new URL('../src', import.meta.url));
const BASE: Record<string, number> = JSON.parse(readFileSync(new URL('./estandarVisual.base.json', import.meta.url), 'utf8'));
// El tema es el único lugar donde se definen colores. Los PDF y los mapas tienen los suyos.
const LIBRES = /(temaYacuiba|lateralYacuiba|listado)\.css$|\/pdf\/|\.test\.|global-error\.tsx$|manifest\.ts$|colores-flota\.ts$/;

function archivos(dir: string): string[] {
  return readdirSync(dir).flatMap((n) => {
    const r = join(dir, n);
    return statSync(r).isDirectory() ? archivos(r) : /\.(css|tsx)$/.test(n) ? [r] : [];
  });
}

/** Colores a mano: sin comentarios y sin contar el respaldo de var(--rol, #color). */
export function coloresAMano(texto: string): number {
  const limpio = texto
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/(^|\s)\/\/.*$/gm, '')
    .replace(/var\(--[\w-]+,\s*#[0-9a-f]{3,8}\)/gi, '')
    .replace(/^:root\s*\{[^}]*\}/gm, '');
  return (limpio.match(/#[0-9a-f]{3,8}\b(?=[\s;,)'"!}])/gi) ?? []).filter((h) => [4, 5, 7, 9].includes(h.length) && !/^#f{3}(f{3})?$/i.test(h)).length;
}

test('ningún archivo agrega colores escritos a mano: se usan los roles del tema', () => {
  const pasados: string[] = [];
  for (const ruta of archivos(RAIZ)) {
    const nombre = relative(RAIZ, ruta).replaceAll('\\', '/');
    if (LIBRES.test('/' + nombre)) continue;
    const n = coloresAMano(readFileSync(ruta, 'utf8'));
    const tope = BASE[nombre] ?? 0;
    if (n > tope) pasados.push(`${nombre}: ${n} colores a mano (tope ${tope}). Use var(--c-…) de temaYacuiba.css`);
  }
  assert.deepEqual(pasados, []);
});

test('el contador reconoce colores a mano y acepta los roles', () => {
  assert.equal(coloresAMano('.a { color: #123456; background: var(--c-palido, #e6f4ea); }'), 1);
  assert.equal(coloresAMano('.a { color: var(--c-texto, #2b1d10); /* #ff0000 */ background: #fff; }'), 0);
  assert.equal(coloresAMano("<i style={{ color: '#5A371B' }} />"), 1);
});

test('la matriz visual nombra cada pantalla del panel', () => {
  const app = join(RAIZ, 'app');
  const rutas = archivos(app)
    .map((r) => relative(app, r).replaceAll('\\', '/'))
    .filter((r) => /(^|\/)page\.tsx$/.test(r))
    .map((r) => '/' + r.replace(/\/?page\.tsx$/, '').split('/').filter((p) => p && !p.startsWith('(')).join('/'));
  const matriz = readFileSync(fileURLToPath(new URL('../../../docs/matriz-visual.csv', import.meta.url)), 'utf8')
    .trim().split('\n').slice(1).map((l) => l.split(';')[0]);
  assert.deepEqual(rutas.filter((r) => !matriz.includes(r)).sort(), [], 'pantallas nuevas sin revisar: agréguelas a docs/matriz-visual.csv');
  assert.deepEqual(matriz.filter((r) => !rutas.includes(r)).sort(), [], 'pantallas que ya no existen');
});
