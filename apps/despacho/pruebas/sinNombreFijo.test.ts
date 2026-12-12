import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

// Fase 0 B: el nombre de la empresa sale de la tabla «empresa» (Configuración → Datos de la empresa).
// Esta prueba falla si el nombre vuelve a quedar fijo en el código:
//  - «Industrias Reynales» en cualquier forma (mayúsculas, minúsculas, varios espacios o partido en dos líneas);
//  - la palabra «Reynales» suelta en un texto (por ejemplo «Firmado por Reynales»).
// Se revisan los archivos del repositorio (git ls-files, también los nuevos aún sin agregar), así no se salta ninguna
// carpeta por su nombre. Quedan fuera solo:
//  - las pruebas: apps/despacho/pruebas/, supabase/tests/ y los archivos *.test.ts (usan nombres de ejemplo);
//  - los comentarios;
//  - las migraciones ya aplicadas y la migración de la empresa (su valor inicial), con su reversión;
//  - los documentos (.md) y los ejemplos de variables (.env.example), que no son código;
//  - las EXCEPCIONES de abajo, cada una con su motivo.
// Los identificadores pegados a otra palabra (firma_reynales, firmaReynales, reynaleschofer) no cuentan: no son texto.
const NOMBRE = /industrias\s+reynales/i;
const PALABRA = /\breynales\b/i;
const RAIZ = fileURLToPath(new URL('../../../', import.meta.url));
const MIGRACION_EMPRESA = '20271001000100_empresa.sql';
const CARPETAS_PRUEBAS = ['apps/despacho/pruebas/', 'supabase/tests/'];
const EXTENSIONES = /\.(ts|tsx|js|jsx|mjs|cjs|json|sql|css|html|toml|ya?ml)$/;

type Excepcion = { patron: RegExp; motivo: string; archivo?: RegExp };
/** Lo que se quita de cada línea antes de buscar el nombre. Agregue aquí solo lo que de verdad no es el nombre de la empresa. */
export const EXCEPCIONES: Excepcion[] = [
  { patron: /Reynales Rastreo/g, motivo: 'nombre del producto (app del panel), no de la empresa' },
  { patron: /Reynales Chofer/g, motivo: 'nombre del producto (app del chofer, así aparece en el teléfono)' },
  {
    patron: /\b(short_name|title): 'Reynales'/g, archivo: /^apps\/despacho\/src\/app\/(manifest|layout)\.tsx?$/,
    motivo: 'nombre corto del producto Reynales Rastreo bajo el ícono del celular',
  },
  {
    patron: /creator="Panel Reynales" producer="Panel Reynales"/g, archivo: /^apps\/despacho\/src\/lib\/pdf\//,
    motivo: 'metadatos del PDF: el programa que lo generó (producer), no el texto del documento',
  },
  { patron: /@reynales\//g, motivo: 'paquetes del repositorio (@reynales/shared, @reynales/despacho…)' },
  { patron: /\bbo\.reynales\.chofer\b/g, motivo: 'identificador de la app en Android' },
  {
    // Solo en minúsculas y pegado a «-», «.», «:» o «/»: nombres de tareas, cachés, almacenamiento del navegador,
    // eventos, proyecto de Expo, dominio de Netlify y agente de las consultas a la SUNAT y al BCB.
    patron: /(?<!\w)reynales(?=[-.:/])|(?<=[-.])reynales(?!\w)/g,
    motivo: 'claves técnicas en minúsculas (reynales-vigilancia, reynales:menu-plegados, reynales-rastreo…)',
  },
  {
    patron: /(['"])reynales\1/g, archivo: /^(apps\/despacho\/src\/lib\/mercado\.ts|supabase\/functions\/(mercado-analisis|wa-analizar)\/)/,
    motivo: 'valor guardado en la base (grupo de mercado «reynales» = ventas propias; emisor de un mensaje), no texto',
  },
  {
    patron: /"EXPO_PUBLIC_EMPRESA_NOMBRE": "Industrias Reynales"/g, archivo: /^apps\/chofer\/eas\.json$/,
    motivo: 'dato de la instalación de Yacuiba: respaldo del nombre en la app del chofer mientras no lo lee de la base',
  },
  {
    patron: /sello «R» de Reynales/g, archivo: /^apps\/chofer\/assets\/fuente-icono\//,
    motivo: 'descripción de un diseño del ícono en el programa que lo dibuja; no sale en la app',
  },
];

/** Archivos del repositorio (los nuevos sin agregar también), con la ruta relativa en formato a/b/c. */
function archivosRepositorio(): string[] {
  const salida = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], {
    cwd: RAIZ, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024,
  });
  return [...new Set(salida.split('\0').filter(Boolean))];
}

/** Migraciones (y reversiones) hasta la de la empresa: ya aplicadas o con el valor inicial. */
function migracionPermitida(rel: string): boolean {
  const partes = rel.split('/');
  if (partes[0] !== 'supabase' || !['migrations', 'revertir'].includes(partes[1] ?? '')) return false;
  return (partes[2] ?? '') <= MIGRACION_EMPRESA;
}

export function seRevisa(rel: string): boolean {
  if (!EXTENSIONES.test(rel)) return false;
  if (/\.test\.tsx?$/.test(rel)) return false;
  if (CARPETAS_PRUEBAS.some((c) => rel.startsWith(c))) return false;
  return !migracionPermitida(rel);
}

/** Quita comentarios /* *\/, // , <!-- --> y, según el tipo de archivo, -- (sql) o # (yaml, toml). No toca «https://». */
export function sinComentarios(texto: string, tipo: 'sql' | 'yaml' | 'otro' = 'otro'): string {
  const vaciar = (m: string) => m.replace(/[^\n]/g, '');
  let t = texto.replace(/\/\*[\s\S]*?\*\//g, vaciar).replace(/<!--[\s\S]*?-->/g, vaciar);
  if (tipo !== 'yaml') t = t.replace(/(^|[^:'"`\\])\/\/.*$/gm, '$1');
  if (tipo === 'sql') t = t.replace(/--.*$/gm, '');
  if (tipo === 'yaml') t = t.replace(/(^|\s)#.*$/gm, '$1');
  return t;
}

/** Lo que queda de una línea al quitar las excepciones que corresponden a ese archivo. */
export function sinExcepciones(linea: string, rel: string): string {
  let l = linea;
  for (const e of EXCEPCIONES) if (!e.archivo || e.archivo.test(rel)) l = l.replace(e.patron, ' ');
  return l;
}

/** Hallazgos de un archivo: el nombre completo (aunque esté partido en dos líneas) y la palabra suelta. */
export function hallazgos(rel: string, texto: string): string[] {
  const tipo = rel.endsWith('.sql') ? 'sql' : /\.(ya?ml|toml)$/.test(rel) ? 'yaml' : 'otro';
  const lineas = sinComentarios(texto, tipo).split('\n').map((l) => sinExcepciones(l, rel));
  const lista: string[] = [];
  lineas.forEach((linea, i) => {
    const siguiente = lineas[i + 1] ?? '';
    const partido = !NOMBRE.test(siguiente) && NOMBRE.test(`${linea}\n${siguiente}`);
    if (NOMBRE.test(linea) || partido || PALABRA.test(linea)) lista.push(`${rel} (línea ${i + 1}): ${linea.trim().slice(0, 100)}`);
  });
  return lista;
}

test('quitar comentarios', () => {
  assert.equal(sinComentarios('a // b\nc'), 'a \nc');
  assert.equal(sinComentarios("x = 'https://a.b'; // nota"), "x = 'https://a.b'; ");
  assert.equal(sinComentarios('/** nota */ y'), ' y');
  assert.equal(sinComentarios('/* a\nb */ y'), '\n y', 'conserva los saltos de línea para numerar bien');
  assert.equal(sinComentarios('<!-- nota --> y'), ' y');
  assert.equal(sinComentarios('select 1; -- nota', 'sql'), 'select 1; ');
  assert.equal(sinComentarios('url: https://a.b # nota', 'yaml'), 'url: https://a.b ');
});

test('detecta el nombre en cualquier forma y la palabra suelta', () => {
  const f = 'apps/despacho/src/x.tsx';
  assert.equal(hallazgos(f, "const a = 'Industrias Reynales';").length, 1);
  assert.equal(hallazgos(f, "const a = 'INDUSTRIAS   REYNALES';").length, 1, 'mayúsculas y varios espacios');
  assert.equal(hallazgos(f, "const a = 'industrias\treynales';").length, 1, 'tabulador');
  assert.equal(hallazgos(f, '<p>Industrias\n  Reynales</p>').length >= 1, true, 'partido en dos líneas');
  assert.equal(hallazgos(f, "titulo: 'Firmado por Reynales'").length, 1);
  assert.equal(hallazgos(f, '<h2>Contacto con Reynales</h2>').length, 1);
  assert.equal(hallazgos(f, "aviso = 'reynales'").length, 1, 'en minúsculas fuera de los valores permitidos');
  // No son el nombre: identificadores y excepciones con su motivo.
  assert.deepEqual(hallazgos(f, 'const firmaReynales = k.firma_reynales_en; // Reynales'), []);
  assert.deepEqual(hallazgos(f, "import { MARCA } from '@reynales/shared';"), []);
  assert.deepEqual(hallazgos(f, "const CLAVE = 'reynales:menu-plegados'; const T = 'reynales-vigilancia';"), []);
  assert.deepEqual(hallazgos(f, '<strong>Reynales Chofer</strong> y Reynales Rastreo'), []);
  assert.deepEqual(hallazgos(f, "const host = 'reynales-rastreo-despacho.netlify.app';"), []);
  // Las excepciones de un archivo no valen en otro.
  assert.equal(hallazgos(f, "grupo === 'reynales'").length, 1);
  assert.deepEqual(hallazgos('apps/despacho/src/lib/mercado.ts', "grupo === 'reynales'"), []);
  assert.equal(hallazgos(f, '<Document creator="Panel Reynales" producer="Panel Reynales">').length, 1);
  assert.deepEqual(hallazgos('apps/despacho/src/lib/pdf/X.tsx', '<Document creator="Panel Reynales" producer="Panel Reynales">'), []);
  assert.equal(hallazgos('apps/despacho/src/lib/pdf/X.tsx', '<Document creator="Panel Reynales" producer="Panel Reynales" title="Reynales">').length, 1);
});

test('solo se dejan fuera las pruebas, no cualquier carpeta con ese nombre', () => {
  assert.equal(seRevisa('apps/despacho/pruebas/x.ts'), false);
  assert.equal(seRevisa('supabase/tests/400_empresa.sql'), false);
  assert.equal(seRevisa('supabase/functions/wa-analizar/analisis.test.ts'), false);
  for (const rel of ['apps/despacho/src/tests/x.ts', 'apps/despacho/src/pruebas/x.tsx', 'apps/chofer/build/x.js', 'apps/chofer/dist/x.js',
    'apps/chofer/android/x.json', 'apps/chofer/ios/x.json', 'packages/shared/src/x.ts']) {
    assert.equal(seRevisa(rel), true, rel);
  }
  assert.equal(seRevisa('supabase/migrations/20270101000100_x.sql'), false, 'migración ya aplicada');
  assert.equal(seRevisa('supabase/migrations/20271101000100_x.sql'), true, 'migración nueva');
  assert.equal(seRevisa('docs/GUIA.md'), false);
});

test('el nombre de la empresa no está fijo en el código', () => {
  const lista = archivosRepositorio().filter(seRevisa);
  assert.ok(lista.length > 300, `se revisan los archivos del repositorio (${lista.length})`);
  for (const rel of ['package.json', 'apps/chofer/src/rastreo.ts', 'apps/chofer/eas.json', 'apps/despacho/public/sw.js', 'supabase/functions/whatsapp-enviar/index.ts']) {
    assert.ok(lista.includes(rel), `revisa ${rel}`);
  }
  const encontrados = lista.flatMap((rel) => hallazgos(rel, readFileSync(join(RAIZ, rel), 'utf8')));
  assert.deepEqual(encontrados, [], 'Use los datos de la empresa (tabla empresa / empresaPublica / useEmpresa) en lugar del nombre fijo');
});

test('la migración de la empresa trae el nombre solo como valor inicial', () => {
  const sql = readFileSync(join(RAIZ, 'supabase', 'migrations', MIGRACION_EMPRESA), 'utf8');
  const lineas = sinComentarios(sql, 'sql').split('\n').filter((l) => NOMBRE.test(l));
  assert.equal(lineas.length, 4, 'la base actual queda con su nombre');
  for (const l of lineas) {
    // valor inicial (razón social si falta en Configuración comercial, y nombre corto) o el texto viejo que se reemplaza
    assert.match(l, /^select coalesce\(nullif|^\s+'Industrias Reynales',$|^\s+v_viejo( text)? :=/, l.trim());
  }
});
