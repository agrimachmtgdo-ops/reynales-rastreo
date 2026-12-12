#!/usr/bin/env node
// Ayudas de scripts/aplicar-migraciones.sh para leer lo que devuelve la CLI de Supabase en JSON.
// Solo lee archivos: no se conecta a nada.
//
//   node scripts/leer-cli-supabase.mjs proyecto <identificador> <archivo>
//       Lee la salida de «supabase projects list --output-format json» e imprime el NOMBRE del proyecto
//       con ese identificador. Termina con 1 (y un mensaje) si no lo encuentra o no entiende el archivo.
//   node scripts/leer-cli-supabase.mjs resumen <archivo> <base> <campo>
//       Lee el resumen que deja «comparar-migraciones.mjs --resumen=…» e imprime un número:
//       registradas | pendientes | anteriores | desconocidas | otraVersion (los cuatro últimos, cuántas son).
import { readFileSync, realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

/** Lista de proyectos de la salida JSON de la CLI (acepta {"projects":[…]} o directamente […]). */
export function proyectosDe(texto) {
  let json;
  try {
    json = JSON.parse(String(texto).trim());
  } catch (e) {
    throw new Error(`La lista de proyectos no es JSON (${e.message}).`);
  }
  if (json && !Array.isArray(json) && json.error) {
    const e = json.error;
    throw new Error(`La CLI de Supabase respondió con un error: ${typeof e === 'string' ? e : e.message || e.code}`);
  }
  const lista = Array.isArray(json) ? json : json?.projects;
  if (!Array.isArray(lista)) throw new Error('La respuesta no trae la lista de proyectos («projects»).');
  return lista;
}

/** Nombre del proyecto con ese identificador (campo ref, o id en versiones antiguas). */
export function nombreProyecto(texto, ref) {
  const p = proyectosDe(texto).find((x) => x && (x.ref === ref || x.id === ref));
  if (!p) throw new Error(`Su token no ve ningún proyecto con el identificador ${ref}. Revise el identificador y el token.`);
  const nombre = String(p.name ?? '').trim();
  if (!nombre) throw new Error(`El proyecto ${ref} no tiene nombre en la respuesta de la CLI.`);
  if (/[\r\n]/.test(nombre)) throw new Error('El nombre del proyecto tiene saltos de línea.');
  return nombre;
}

/** Un número del resumen de comparar-migraciones.mjs. */
export function campoResumen(texto, base, campo) {
  const r = JSON.parse(String(texto))[base];
  if (!r) throw new Error(`El resumen no trae la base «${base}».`);
  const v = r[campo];
  if (typeof v === 'number') return v;
  if (Array.isArray(v)) return v.length;
  throw new Error(`El resumen no trae «${campo}».`);
}

export function principal(args, { leer = (r) => readFileSync(r, 'utf8'), escribir = console.log, error = console.error } = {}) {
  try {
    if (args[0] === 'proyecto' && args.length === 3) {
      escribir(nombreProyecto(leer(args[2]), args[1]));
      return 0;
    }
    if (args[0] === 'resumen' && args.length === 4) {
      escribir(String(campoResumen(leer(args[1]), args[2], args[3])));
      return 0;
    }
  } catch (e) {
    error(e.message);
    return 1;
  }
  error('Uso: node scripts/leer-cli-supabase.mjs proyecto <identificador> <archivo> | resumen <archivo> <base> <campo>');
  return 64;
}

const esPrincipal = (() => {
  try {
    return process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
})();
if (esPrincipal) process.exitCode = principal(process.argv.slice(2));
