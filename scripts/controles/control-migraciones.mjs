#!/usr/bin/env node
// Control automático 1 · «Números de migración».
//
// Uso:  node scripts/controles/control-migraciones.mjs [--base origin/main]      (también: BASE_REF=… o un argumento)
//
// Una migración que ya se aplicó en Supabase NO se renombra, no se borra y no se edita: Supabase la recuerda por su
// número y no vuelve a leerla, así que el cambio nunca llegaría a la base (o la siguiente migración chocaría).
// Falla (código 1) si, comparado con la base:
//   · un archivo que ya existía en supabase/migrations fue renombrado, borrado o modificado;
//   · dos archivos tienen el mismo número de versión (los dígitos antes del primer «_»);
//   · un nombre no sigue el formato 20280101000100_nombre_en_minusculas.sql.
// Los problemas viejos que ya estaban en el repositorio se listan en migraciones-excepciones.json (hoy no hay ninguno),
// para que solo fallen los nuevos. Solo lee archivos y git.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { RAIZ, cambiosDesde, esPrincipal, leerBase } from './comun.mjs';

export const CARPETA = 'supabase/migrations';
export const FORMATO = /^\d{14}_[a-z0-9_]+\.sql$/;

/** Lee migraciones-excepciones.json: { formato: [nombres], version_repetida: [nombres] }. */
export function leerExcepciones(ruta = join(RAIZ, 'scripts/controles/migraciones-excepciones.json')) {
  const j = JSON.parse(readFileSync(ruta, 'utf8'));
  return { formato: new Set(j.formato ?? []), version_repetida: new Set(j.version_repetida ?? []) };
}

/** Problemas de nombre y de número repetido en la lista de archivos de la carpeta. */
export function revisarNombres(nombres, excepciones = { formato: new Set(), version_repetida: new Set() }) {
  const problemas = [];
  for (const n of nombres) {
    if (!FORMATO.test(n) && !excepciones.formato.has(n)) {
      problemas.push(
        `«${n}»: el nombre no sigue el formato AAAAMMDDHHMMSS_nombre.sql (14 dígitos, «_», solo minúsculas, números y «_», ` +
          `terminado en .sql). Renómbrelo antes de aplicarlo; si ya está aplicado en Supabase, agréguelo a ` +
          `scripts/controles/migraciones-excepciones.json con su motivo.`,
      );
    }
  }
  const porVersion = new Map();
  for (const n of nombres) {
    const version = n.split('_')[0];
    if (!porVersion.has(version)) porVersion.set(version, []);
    porVersion.get(version).push(n);
  }
  for (const [version, grupo] of porVersion) {
    if (grupo.length < 2) continue;
    if (grupo.every((n) => excepciones.version_repetida.has(n))) continue;
    problemas.push(
      `El número ${version} está repetido en ${grupo.map((n) => `«${n}»`).join(' y ')}. Supabase guarda una sola ` +
        `migración por número: la otra no se aplicaría nunca. Dele a la migración NUEVA el número siguiente libre ` +
        `(no cambie la que ya está aplicada).`,
    );
  }
  return problemas;
}

/** Problemas en los cambios (git diff) frente a la base: renombrar, borrar o editar una migración existente. */
export function revisarCambios(cambios) {
  const problemas = [];
  for (const c of cambios) {
    if (c.estado === 'A' || c.estado === 'C') continue; // archivo nuevo (o copia nueva): está bien
    if (c.estado === 'M' || c.estado === 'T') {
      problemas.push(
        `«${c.ruta}» ya existía y fue modificado. Una migración aplicada no se edita: Supabase no la vuelve a leer. ` +
          `Deshaga el cambio en ese archivo («git checkout origin/main -- ${c.ruta}») y escriba la corrección en una ` +
          `migración nueva con el número siguiente.`,
      );
    } else if (c.estado === 'D') {
      problemas.push(
        `«${c.ruta}» fue borrado. Una migración aplicada no se borra (la base ya la tiene y la reversión la necesita). ` +
          `Restáurelo («git checkout origin/main -- ${c.ruta}»); para deshacer su efecto, escriba una migración nueva.`,
      );
    } else if (c.estado === 'R') {
      problemas.push(
        `«${c.anterior}» fue renombrado a «${c.ruta}». Una migración aplicada no se renumera ni se renombra: Supabase ` +
          `la volvería a aplicar con el nombre nuevo. Devuélvale su nombre original.`,
      );
    } else {
      problemas.push(`«${c.ruta}»: cambio no permitido (estado git «${c.estado}») en una migración existente.`);
    }
  }
  return problemas;
}

/** Corre el control completo; devuelve { problemas, aviso }. */
export function controlar({ base, raiz = RAIZ, excepciones = leerExcepciones(join(raiz, 'scripts/controles/migraciones-excepciones.json')) }) {
  const carpeta = join(raiz, CARPETA);
  const nombres = readdirSync(carpeta).filter((n) => statSync(join(carpeta, n)).isFile()).sort();
  const problemas = revisarNombres(nombres, excepciones);
  let aviso = null;
  if (base === null) aviso = 'Sin commit anterior con el cual comparar: solo se revisan nombres y números.';
  else problemas.push(...revisarCambios(cambiosDesde(base, [CARPETA], raiz)));
  return { problemas, aviso, total: nombres.length };
}

if (esPrincipal(import.meta.url)) {
  try {
    const base = leerBase();
    const { problemas, aviso, total } = controlar({ base });
    if (aviso) console.log(`Aviso: ${aviso}`);
    if (problemas.length) {
      console.error(`✘ Números de migración: ${problemas.length} problema(s) (comparado con ${base ?? '—'}):\n`);
      for (const p of problemas) console.error(`  · ${p}\n`);
      process.exit(1);
    }
    console.log(`✔ Números de migración: ${total} archivos con nombre y número correctos; ninguna migración existente cambió (base ${base ?? '—'}).`);
  } catch (e) {
    console.error(`✘ Números de migración: ${e.message}`);
    process.exit(1);
  }
}
