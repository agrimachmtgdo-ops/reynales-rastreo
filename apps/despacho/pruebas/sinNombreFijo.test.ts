import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

// Fase 0 B: el nombre de la empresa sale de la tabla «empresa» (Configuración → Datos de la empresa).
// Esta prueba falla si el nombre vuelve a quedar fijo en el código. Se permite solo en:
//  - pruebas (carpetas pruebas/ y tests/, archivos *.test.ts),
//  - comentarios,
//  - las migraciones ya aplicadas y la migración de la empresa (su valor inicial), con su reversión,
//  - documentos (.md).
const NOMBRE = ['Industrias', 'Reynales'].join(' ');
const RAIZ = fileURLToPath(new URL('../../../', import.meta.url));
const MIGRACION_EMPRESA = '20271001000100_empresa.sql';
const CARPETAS = ['apps', 'packages', 'supabase'];
const SALTAR = new Set(['node_modules', '.next', '.expo', 'dist', 'build', 'android', 'ios', '.turbo', 'pruebas', 'tests', 'coverage']);
const EXTENSIONES = /\.(ts|tsx|js|jsx|mjs|cjs|json|sql|css|html|toml|ya?ml)$/;

function archivos(carpeta: string, lista: string[] = []): string[] {
  for (const nombre of readdirSync(carpeta)) {
    if (SALTAR.has(nombre)) continue;
    const ruta = join(carpeta, nombre);
    const info = statSync(ruta);
    if (info.isDirectory()) archivos(ruta, lista);
    else if (EXTENSIONES.test(nombre) && !/\.test\.tsx?$/.test(nombre)) lista.push(ruta);
  }
  return lista;
}

/** Migraciones (y reversiones) hasta la de la empresa: ya aplicadas o con el valor inicial. */
function migracionPermitida(rel: string): boolean {
  const partes = rel.split(sep);
  if (partes[0] !== 'supabase' || !['migrations', 'revertir'].includes(partes[1] ?? '')) return false;
  return (partes[2] ?? '') <= MIGRACION_EMPRESA;
}

/** Quita comentarios /* *\/, // y -- (sql). No toca «https://». */
export function sinComentarios(texto: string, sql: boolean): string {
  let t = texto.replace(/\/\*[\s\S]*?\*\//g, '');
  t = t.replace(/(^|[^:'"`\\])\/\/.*$/gm, '$1');
  if (sql) t = t.replace(/--.*$/gm, '');
  return t;
}

test('quitar comentarios', () => {
  assert.equal(sinComentarios('a // b\nc', false).trim(), 'a \nc'.trim());
  assert.equal(sinComentarios("x = 'https://a.b'; // nota", false), "x = 'https://a.b'; ");
  assert.equal(sinComentarios('/** nota */ y', false), ' y');
  assert.equal(sinComentarios("select 1; -- nota", true), 'select 1; ');
});

test(`el nombre «${NOMBRE}» no está fijo en el código`, () => {
  const encontrados: string[] = [];
  const lista = [...CARPETAS.flatMap((c) => archivos(join(RAIZ, c))), join(RAIZ, 'package.json')];
  assert.ok(lista.length > 200, 'se revisan los archivos del repositorio');
  for (const ruta of lista) {
    const rel = relative(RAIZ, ruta);
    if (migracionPermitida(rel)) continue;
    const texto = readFileSync(ruta, 'utf8');
    if (!texto.includes(NOMBRE)) continue;
    const limpio = sinComentarios(texto, ruta.endsWith('.sql'));
    limpio.split('\n').forEach((linea, i) => {
      if (linea.includes(NOMBRE)) encontrados.push(`${rel} (cerca de la línea ${i + 1}): ${linea.trim().slice(0, 100)}`);
    });
  }
  assert.deepEqual(encontrados, [], 'Use los datos de la empresa (tabla empresa / empresaPublica) en lugar del nombre fijo');
});

test('la migración de la empresa trae el nombre solo como valor inicial', () => {
  const sql = readFileSync(join(RAIZ, 'supabase', 'migrations', MIGRACION_EMPRESA), 'utf8');
  const lineas = sinComentarios(sql, true).split('\n').filter((l) => l.includes(NOMBRE));
  assert.equal(lineas.length, 4, 'la base actual queda con su nombre');
  for (const l of lineas) {
    // valor inicial (razón social si falta en Configuración comercial, y nombre corto) o el texto viejo que se reemplaza
    assert.match(l, /^select coalesce\(nullif|^\s+'Industrias Reynales',$|^\s+v_viejo( text)? :=/, l.trim());
  }
});
