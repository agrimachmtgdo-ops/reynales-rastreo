#!/usr/bin/env node
// Compara las migraciones aplicadas en una o varias bases con las de supabase/migrations.
//
// Uso:
//   node scripts/comparar-migraciones.mjs <archivo> [<archivo>...]
//   node scripts/comparar-migraciones.mjs yacuiba=lista-yacuiba.txt monteagudo=lista-monteagudo.txt
//   supabase migration list --linked | node scripts/comparar-migraciones.mjs -
//
// Cada archivo puede ser:
//   · la salida de «supabase migration list» (tabla Local | Remote | Time): se usa la columna Remote;
//   · una lista de versiones, una por línea, por ejemplo el resultado de
//       select version from supabase_migrations.schema_migrations order by 1;
//     (también acepta nombres de archivo como 20261127000100_extensiones_y_tipos.sql).
//
// Avisa si una base quedó atrás (le faltan migraciones del repositorio), si le faltan migraciones ANTERIORES a la
// última que tiene (la CLI no las aplica sin --include-all) o si tiene migraciones que el repositorio no conoce.
// Solo lee archivos: no se conecta a ninguna base.
//
// Resultado (código de salida): 0 todas al día · 1 alguna quedó atrás · 2 alguna tiene migraciones desconocidas
// (3 si pasan las dos cosas) · 64 uso incorrecto o archivo que no se entiende.
import { readdirSync, readFileSync, realpathSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const VERSION = /^\d{14}$/;
const RAIZ = join(dirname(fileURLToPath(import.meta.url)), '..');

/** Versiones del repositorio: el número al inicio de cada archivo .sql de la carpeta de migraciones. */
export function versionesRepositorio(carpeta = join(RAIZ, 'supabase', 'migrations')) {
  const versiones = readdirSync(carpeta)
    .filter((f) => f.endsWith('.sql'))
    .map((f) => f.split('_')[0])
    .filter((v) => VERSION.test(v));
  return [...new Set(versiones)].sort();
}

/**
 * Lee las versiones aplicadas en una base a partir de un texto.
 * Devuelve { versiones, formato } con formato 'cli' (tabla de supabase migration list) o 'lista'.
 * Lanza un error en español si el texto no se entiende.
 */
export function leerVersionesAplicadas(texto) {
  const lineas = String(texto).replace(/\r/g, '').split('\n');
  const tabla = lineas.some((l) => /\bLocal\b/i.test(l) && /\bRemote\b/i.test(l) && l.includes('|'));
  const versiones = new Set();
  if (tabla) {
    for (const l of lineas) {
      if (!l.includes('|')) continue;
      const columnas = l.split('|').map((c) => c.trim());
      if (columnas.length < 2) continue;
      const remota = columnas[1];
      if (VERSION.test(remota)) versiones.add(remota);
    }
    return { versiones: [...versiones].sort(), formato: 'cli' };
  }
  for (const l of lineas) {
    const t = l.trim();
    if (!t || t.startsWith('#') || t.startsWith('--')) continue;
    // Encabezados o pies de psql («version», «-------», «(231 rows)»): se ignoran.
    if (/^version$/i.test(t) || /^-+$/.test(t) || /^\(\d+ (rows?|filas?)\)$/i.test(t)) continue;
    const v = t.replace(/^['"]|['"],?$/g, '').split('_')[0];
    if (!VERSION.test(v)) {
      throw new Error(`No entiendo la línea «${t.slice(0, 60)}»: se espera una versión de 14 dígitos por línea o la salida de «supabase migration list».`);
    }
    versiones.add(v);
  }
  if (versiones.size === 0) {
    throw new Error('No encontré ninguna versión. Si la base está vacía, pase la salida de «supabase migration list».');
  }
  return { versiones: [...versiones].sort(), formato: 'lista' };
}

/** Compara lo aplicado en una base con lo del repositorio. */
export function comparar(aplicadas, repositorio) {
  const enBase = new Set(aplicadas);
  const enRepo = new Set(repositorio);
  const pendientes = repositorio.filter((v) => !enBase.has(v));
  const desconocidas = aplicadas.filter((v) => !enRepo.has(v)).sort();
  const ultima = aplicadas.length ? [...aplicadas].sort().at(-1) : null;
  const anteriores = ultima ? pendientes.filter((v) => v < ultima) : [];
  const estado = pendientes.length === 0 && desconocidas.length === 0 ? 'al_dia' : desconocidas.length ? 'desconocidas' : 'atrasada';
  return { estado, pendientes, desconocidas, anteriores, ultima, aplicadas: aplicadas.length, total: repositorio.length };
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
    lineas.push(`⚠ ${nombre}: quedó atrás. Le faltan ${r.pendientes.length} de ${r.total} migraciones del repositorio: ${lista(r.pendientes)}.`);
    if (r.anteriores.length) {
      lineas.push(`  ${r.anteriores.length} de ellas son anteriores a la última que tiene la base (${r.ultima}): ${lista(r.anteriores)}.`
        + ' La CLI no las aplica sola; revise que no choquen y use scripts/aplicar-migraciones.sh con --incluir-anteriores.');
    }
  }
  if (r.desconocidas.length) {
    lineas.push(`✖ ${nombre}: tiene ${r.desconocidas.length} migración(es) que el repositorio no conoce: ${lista(r.desconocidas)}.`
      + ' Alguien la aplicó a mano o viene de una rama sin fusionar. No aplique nada hasta aclararlo.');
  }
  return lineas.join('\n');
}

function nombreYRuta(arg) {
  const i = arg.indexOf('=');
  if (i > 0) return { nombre: arg.slice(0, i), ruta: arg.slice(i + 1) };
  return { nombre: arg === '-' ? 'base' : basename(arg).replace(/\.[^.]+$/, ''), ruta: arg };
}

export function principal(args, { leer = (r) => readFileSync(r === '-' ? 0 : r, 'utf8'), repositorio = versionesRepositorio(), escribir = console.log, error = console.error } = {}) {
  if (args.length === 0 || args.includes('--ayuda') || args.includes('-h')) {
    error('Uso: node scripts/comparar-migraciones.mjs [nombre=]<archivo|-> [...]\n'
      + '  El archivo es la salida de «supabase migration list» o una lista de versiones (una por línea).');
    return 64;
  }
  if (repositorio.length === 0) {
    error('No encontré migraciones en supabase/migrations.');
    return 64;
  }
  const resultados = [];
  for (const arg of args) {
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
    const r = comparar(leido.versiones, repositorio);
    resultados.push(r);
    escribir(informe(nombre, r));
  }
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
