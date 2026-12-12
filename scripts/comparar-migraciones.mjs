#!/usr/bin/env node
// Compara las migraciones aplicadas en una o varias bases con las de supabase/migrations.
//
// Uso:
//   node scripts/comparar-migraciones.mjs <archivo> [<archivo>...]
//   node scripts/comparar-migraciones.mjs yacuiba=lista-yacuiba.txt monteagudo=lista-monteagudo.txt
//   npx --yes supabase@3.6.0 migration list --remote --output-format json | node scripts/comparar-migraciones.mjs -
//   node scripts/comparar-migraciones.mjs --resumen=resumen.json base=lista.json   (deja además un resumen en JSON)
//
// Cada archivo puede ser:
//   · la salida JSON de «supabase migration list --output-format json» ({"migrations":[{"local","remote",…}]}),
//     que es la que usa scripts/aplicar-migraciones.sh y la que imprime la CLI en «modo agente»;
//   · la tabla de «supabase migration list» (Local | Remote | Time), con o sin comillas invertidas
//     (la CLI 3.x escribe `20260101000100`): se usa la columna Remote;
//   · lo que copia el SQL Editor de Supabase o imprime psql para
//       select version, name from supabase_migrations.schema_migrations order by 1;
//     (tabla markdown «| version | name |», tabla de psql, CSV o una versión por línea; la columna name es opcional);
//   · una lista de versiones o de nombres de archivo (20261127000100_extensiones_y_tipos.sql), una por línea.
//
// Avisa si una base quedó atrás (le faltan migraciones del repositorio), si le faltan migraciones ANTERIORES a la
// última que tiene (la CLI no las aplica sin --include-all) o si tiene migraciones que el repositorio no conoce.
// Si la lista trae el nombre (columna name) y una migración desconocida se llama igual que una pendiente del
// repositorio, propone cómo alinear el registro con «supabase migration repair» (no lo corre).
// Solo lee archivos: no se conecta a ninguna base.
//
// Resultado (código de salida): 0 todas al día · 1 alguna quedó atrás · 2 alguna tiene migraciones desconocidas
// (3 si pasan las dos cosas) · 64 uso incorrecto o archivo que no se entiende.
import { readdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const VERSION = /^\d{14}$/;
const RAIZ = join(dirname(fileURLToPath(import.meta.url)), '..');
/** Versión de la CLI de Supabase que usan los scripts y la guía (fijada a propósito). */
export const VERSION_CLI = '3.6.0';
const CLI = `npx --yes supabase@${VERSION_CLI}`;

/** Archivos .sql de la carpeta de migraciones: [{ version, nombre }]. */
function archivosMigracion(carpeta) {
  return readdirSync(carpeta)
    .filter((f) => f.endsWith('.sql'))
    .map((f) => {
      const base = f.replace(/\.sql$/, '');
      const i = base.indexOf('_');
      return { version: i > 0 ? base.slice(0, i) : base, nombre: i > 0 ? base.slice(i + 1) : '' };
    })
    .filter((m) => VERSION.test(m.version));
}

/** Versiones del repositorio: el número al inicio de cada archivo .sql de la carpeta de migraciones. */
export function versionesRepositorio(carpeta = join(RAIZ, 'supabase', 'migrations')) {
  return [...new Set(archivosMigracion(carpeta).map((m) => m.version))].sort();
}

/** Nombre de cada migración del repositorio (lo que va después de la versión): Map versión → nombre. */
export function nombresRepositorio(carpeta = join(RAIZ, 'supabase', 'migrations')) {
  return new Map(archivosMigracion(carpeta).map((m) => [m.version, m.nombre]));
}

/** Quita espacios, comillas invertidas (CLI 3.x) y comillas simples o dobles de una celda. */
const celda = (c) => String(c ?? '').trim().replace(/^`+|`+$/g, '').replace(/^['"]|['"],?$/g, '').trim();
/** Línea de separación de una tabla: «----|----», «| --- | --- |», «-----+-----». */
const esSeparador = (l) => /^[\s|:+\-=]+$/.test(l) && l.includes('-');
/** Celdas de una fila con «|», sin las barras de los extremos (markdown). */
const celdasTabla = (l) => l.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(celda);

function errorDeCli(json) {
  const e = json && typeof json === 'object' && !Array.isArray(json) ? json.error : null;
  if (!e) return null;
  return typeof e === 'string' ? e : e.message || e.code || JSON.stringify(e);
}

/** JSON de «supabase migration list --output-format json». */
function leerJson(texto) {
  let json;
  try {
    json = JSON.parse(texto);
  } catch (e) {
    throw new Error(`El archivo parece JSON pero no se puede leer (${e.message}).`);
  }
  const fallo = errorDeCli(json);
  if (fallo) throw new Error(`La CLI de Supabase respondió con un error: ${fallo}`);
  if (!json || !Array.isArray(json.migrations)) {
    throw new Error('El JSON no trae la lista «migrations» de «supabase migration list --output-format json».');
  }
  const versiones = new Set();
  let locales = 0;
  for (const m of json.migrations) {
    const remota = celda(m?.remote);
    const local = celda(m?.local);
    if (remota && !VERSION.test(remota)) throw new Error(`Versión remota que no entiendo: «${remota.slice(0, 40)}».`);
    if (local && !VERSION.test(local)) throw new Error(`Versión local que no entiendo: «${local.slice(0, 40)}».`);
    if (remota) versiones.add(remota);
    if (local) locales += 1;
  }
  return { versiones: [...versiones].sort(), nombres: new Map(), formato: 'json', locales };
}

/** Celdas de la tabla de la CLI: se parte en «|» sin quitar nada (una fila sin Local empieza con «|»). */
const celdasCli = (l) => l.split('|').map(celda);

/** Tabla de texto de «supabase migration list» (Local | Remote | Time), con o sin comillas invertidas. */
function leerTablaCli(lineas, iEncabezado) {
  const encabezado = celdasCli(lineas[iEncabezado]).map((c) => c.toLowerCase());
  const iLocal = encabezado.indexOf('local');
  const iRemota = encabezado.indexOf('remote');
  const versiones = new Set();
  let filas = 0;
  let conVersion = 0;
  for (const l of lineas.slice(iEncabezado + 1)) {
    if (!l.includes('|') || esSeparador(l)) continue;
    const columnas = celdasCli(l);
    filas += 1;
    for (const [i, cual] of [[iLocal, 'local'], [iRemota, 'remota']]) {
      const c = columnas[i] ?? '';
      if (c && !VERSION.test(c)) throw new Error(`No entiendo la versión ${cual} «${c.slice(0, 40)}» de la tabla de «supabase migration list».`);
      if (c) conVersion += 1;
    }
    if (columnas[iRemota]) versiones.add(columnas[iRemota]);
  }
  if (filas > 0 && conVersion === 0) {
    throw new Error('La tabla de «supabase migration list» tiene filas pero no salió ninguna versión. Puede que la CLI haya'
      + ' cambiado de formato: use «--output-format json».');
  }
  return { versiones: [...versiones].sort(), nombres: new Map(), formato: 'cli' };
}

/** Tabla con encabezado «version» (markdown del SQL Editor, psql, CSV o tabuladores); «name» es opcional. */
function leerTablaVersion(lineas, iEncabezado, sep) {
  const partir = (l) => (sep === '|' ? celdasTabla(l) : l.split(sep).map(celda));
  const encabezado = partir(lineas[iEncabezado]).map((c) => c.toLowerCase());
  const iVersion = encabezado.indexOf('version');
  const iNombre = encabezado.indexOf('name');
  const versiones = new Set();
  const nombres = new Map();
  let filas = 0;
  for (const l of lineas.slice(iEncabezado + 1)) {
    const t = l.trim();
    if (!t || esSeparador(t) || /^\(\d+ (rows?|filas?)\)$/i.test(t)) continue;
    const columnas = partir(t);
    const v = columnas[iVersion] ?? '';
    filas += 1;
    if (!VERSION.test(v)) throw new Error(`No entiendo la versión «${v.slice(0, 40)}» de la fila «${t.slice(0, 60)}».`);
    versiones.add(v);
    if (iNombre >= 0 && columnas[iNombre]) nombres.set(v, columnas[iNombre]);
  }
  if (filas === 0) {
    throw new Error('La tabla no tiene ninguna fila. Si la base está vacía, pase la salida JSON de «supabase migration list».');
  }
  return { versiones: [...versiones].sort(), nombres, formato: 'version' };
}

/**
 * Lee las versiones aplicadas en una base a partir de un texto.
 * Devuelve { versiones, nombres, formato } con formato 'json', 'cli', 'version' (tabla con encabezado) o 'lista'.
 * nombres es un Map versión → nombre (vacío si la entrada no trae nombres).
 * Lanza un error en español si el texto no se entiende.
 */
export function leerVersionesAplicadas(texto) {
  const limpio = String(texto).replace(/\r/g, '').replace(/^﻿/, '');
  const recortado = limpio.trim();
  if (recortado.startsWith('{') || recortado.startsWith('[')) return leerJson(recortado);
  const lineas = limpio.split('\n');

  const iCli = lineas.findIndex((l) => {
    if (!l.includes('|')) return false;
    const c = celdasCli(l).map((x) => x.toLowerCase());
    return c.includes('local') && c.includes('remote');
  });
  if (iCli >= 0) return leerTablaCli(lineas, iCli);

  const iVersion = lineas.findIndex((l) => {
    for (const sep of ['|', '\t', ',']) {
      if (l.includes(sep) && (sep === '|' ? celdasTabla(l) : l.split(sep).map(celda)).some((c) => c.toLowerCase() === 'version')) return true;
    }
    return false;
  });
  if (iVersion >= 0) {
    const l = lineas[iVersion];
    return leerTablaVersion(lineas, iVersion, l.includes('|') ? '|' : l.includes('\t') ? '\t' : ',');
  }

  const versiones = new Set();
  const nombres = new Map();
  for (const l of lineas) {
    const t = l.trim();
    if (!t || t.startsWith('#') || t.startsWith('--')) continue;
    // Encabezados o pies de psql («version», «-------», «(231 rows)»): se ignoran.
    if (/^version$/i.test(t) || /^-+$/.test(t) || /^\(\d+ (rows?|filas?)\)$/i.test(t)) continue;
    const partes = t.split(/\s+/).map(celda).filter(Boolean);
    const primero = (partes[0] ?? '').replace(/\.sql$/, '');
    const i = primero.indexOf('_');
    const v = i > 0 ? primero.slice(0, i) : primero;
    if (!VERSION.test(v)) {
      throw new Error(`No entiendo la línea «${t.slice(0, 60)}»: se espera una versión de 14 dígitos por línea o la salida de «supabase migration list».`);
    }
    versiones.add(v);
    const nombre = i > 0 ? primero.slice(i + 1) : partes[1];
    if (nombre) nombres.set(v, nombre);
  }
  if (versiones.size === 0) {
    throw new Error('No encontré ninguna versión. Si la base está vacía, pase la salida JSON de «supabase migration list».');
  }
  return { versiones: [...versiones].sort(), nombres, formato: 'lista' };
}

/**
 * Compara lo aplicado en una base con lo del repositorio.
 * Con los nombres (opcional) detecta migraciones aplicadas con otra versión: una desconocida de la base que se llama
 * igual que UNA pendiente del repositorio (por ejemplo, aplicada desde el SQL Editor o con el conector).
 */
export function comparar(aplicadas, repositorio, { nombresBase = new Map(), nombresRepo = new Map() } = {}) {
  const enBase = new Set(aplicadas);
  const enRepo = new Set(repositorio);
  const pendientes = repositorio.filter((v) => !enBase.has(v));
  const desconocidas = aplicadas.filter((v) => !enRepo.has(v)).sort();
  const ultima = aplicadas.length ? [...aplicadas].sort().at(-1) : null;
  const anteriores = ultima ? pendientes.filter((v) => v < ultima) : [];
  const pendientesPorNombre = new Map();
  for (const v of pendientes) {
    const n = nombresRepo.get(v);
    if (n) pendientesPorNombre.set(n, [...(pendientesPorNombre.get(n) ?? []), v]);
  }
  const usadas = new Map();
  for (const v of desconocidas) {
    const n = nombresBase.get(v);
    if (n) usadas.set(n, (usadas.get(n) ?? 0) + 1);
  }
  const otraVersion = [];
  for (const v of desconocidas) {
    const n = nombresBase.get(v);
    const candidatas = n ? pendientesPorNombre.get(n) ?? [] : [];
    // Solo si el nombre señala a una sola pendiente y lo usa una sola desconocida: si hay duda, no se propone nada.
    if (candidatas.length === 1 && usadas.get(n) === 1) otraVersion.push({ base: v, repositorio: candidatas[0], nombre: n });
  }
  const estado = pendientes.length === 0 && desconocidas.length === 0 ? 'al_dia' : desconocidas.length ? 'desconocidas' : 'atrasada';
  return { estado, pendientes, desconocidas, anteriores, otraVersion, ultima, aplicadas: aplicadas.length, total: repositorio.length };
}

/** Código de salida para un conjunto de resultados. */
export function codigoSalida(resultados) {
  let c = 0;
  for (const r of resultados) {
    if (r.pendientes.length) c |= 1;
    if (r.desconocidas.length) c |= 2;
  }
  return c;
}

const lista = (vs, max = 10) => vs.slice(0, max).join(', ') + (vs.length > max ? ` y ${vs.length - max} más` : '');

/** Texto en español para una base. */
export function informe(nombre, r) {
  const lineas = [];
  if (r.estado === 'al_dia') {
    lineas.push(`✔ ${nombre}: al día (${r.aplicadas} de ${r.total} migraciones aplicadas).`);
    return lineas.join('\n');
  }
  if (r.pendientes.length) {
    if (r.aplicadas === 0) {
      lineas.push(`⚠ ${nombre}: no tiene ninguna migración registrada. Le faltan las ${r.total} del repositorio: ${lista(r.pendientes)}.`);
    } else {
      lineas.push(`⚠ ${nombre}: quedó atrás. Le faltan ${r.pendientes.length} de ${r.total} migraciones del repositorio: ${lista(r.pendientes)}.`);
    }
    if (r.anteriores.length) {
      lineas.push(`  ${r.anteriores.length} de ellas son anteriores a la última que tiene la base (${r.ultima}): ${lista(r.anteriores)}.`
        + ' La CLI no las aplica sola; revise que no choquen y use scripts/aplicar-migraciones.sh con --incluir-anteriores.');
    }
  }
  if (r.desconocidas.length) {
    lineas.push(`✖ ${nombre}: tiene ${r.desconocidas.length} migración(es) que el repositorio no conoce: ${lista(r.desconocidas)}.`
      + ' Alguien la aplicó a mano o viene de una rama sin fusionar. No aplique nada hasta aclararlo.');
  }
  if (r.otraVersion?.length) {
    lineas.push(`  ${r.otraVersion.length} de las desconocidas se llaman igual que una pendiente del repositorio: probablemente es la`
      + ' misma migración, aplicada con otra versión (SQL Editor o conector). Revise con Claude que el contenido sea el mismo'
      + ' y, solo entonces, alinee el registro de versiones (no cambia tablas ni datos), con la carpeta vinculada a esa base:');
    for (const p of r.otraVersion.slice(0, 20)) lineas.push(`    · ${p.nombre}: en la base ${p.base}, en el repositorio ${p.repositorio}`);
    lineas.push(`    ${CLI} migration repair --remote --status reverted ${r.otraVersion.map((p) => p.base).join(' ')}`);
    lineas.push(`    ${CLI} migration repair --remote --status applied ${r.otraVersion.map((p) => p.repositorio).join(' ')}`);
  }
  return lineas.join('\n');
}

function nombreYRuta(arg) {
  const i = arg.indexOf('=');
  if (i > 0) return { nombre: arg.slice(0, i), ruta: arg.slice(i + 1) };
  return { nombre: arg === '-' ? 'base' : basename(arg).replace(/\.[^.]+$/, ''), ruta: arg };
}

const USO = 'Uso: node scripts/comparar-migraciones.mjs [--resumen=<archivo.json>] [nombre=]<archivo|-> [...]\n'
  + '  El archivo es la salida de «supabase migration list» (JSON o tabla), lo que copia el SQL Editor de\n'
  + '  «select version, name from supabase_migrations.schema_migrations order by 1» o una lista de versiones.';

export function principal(args, {
  leer = (r) => readFileSync(r === '-' ? 0 : r, 'utf8'),
  repositorio = versionesRepositorio(),
  nombresRepo = nombresRepositorio(),
  escribir = console.log,
  error = console.error,
  guardar = (ruta, texto) => writeFileSync(ruta, texto),
} = {}) {
  let rutaResumen = null;
  const archivos = [];
  for (const a of args) {
    if (a === '--ayuda' || a === '-h') {
      error(USO);
      return 64;
    }
    if (a.startsWith('--resumen=')) rutaResumen = a.slice('--resumen='.length);
    else if (a.startsWith('--')) {
      error(`Opción desconocida: ${a}\n${USO}`);
      return 64;
    } else archivos.push(a);
  }
  if (archivos.length === 0 || rutaResumen === '') {
    error(USO);
    return 64;
  }
  if (repositorio.length === 0) {
    error('No encontré migraciones en supabase/migrations.');
    return 64;
  }
  const resultados = [];
  const resumen = {};
  for (const arg of archivos) {
    const { nombre, ruta } = nombreYRuta(arg);
    let texto;
    try {
      texto = leer(ruta);
    } catch (e) {
      error(`No pude leer «${ruta}»: ${e.message}`);
      return 64;
    }
    let leido;
    try {
      leido = leerVersionesAplicadas(texto);
    } catch (e) {
      error(`${nombre}: ${e.message}`);
      return 64;
    }
    // La CLI lista también las migraciones locales: si no son las del repositorio, se corrió en otra carpeta.
    if (leido.formato === 'json' && leido.locales !== repositorio.length) {
      error(`${nombre}: la CLI listó ${leido.locales} migraciones locales y el repositorio tiene ${repositorio.length}.`
        + ' Corra la CLI desde la carpeta del repositorio, actualizada.');
      return 64;
    }
    const r = comparar(leido.versiones, repositorio, { nombresBase: leido.nombres, nombresRepo });
    resultados.push(r);
    resumen[nombre] = { ...r, registradas: r.aplicadas, formato: leido.formato };
    escribir(informe(nombre, r));
  }
  if (rutaResumen) guardar(rutaResumen, `${JSON.stringify(resumen, null, 2)}\n`);
  return codigoSalida(resultados);
}

const esPrincipal = (() => {
  try {
    return process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
})();
if (esPrincipal) process.exitCode = principal(process.argv.slice(2));
