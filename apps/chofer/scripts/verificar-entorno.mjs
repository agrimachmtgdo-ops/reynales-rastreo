// Antes de publicar una actualización a distancia de la app del chofer: comprueba que la dirección y la clave pública
// de la base estén puestas, bien escritas y que sean las del perfil de eas.json al que se publica.
// Uso: node scripts/verificar-entorno.mjs <perfil>     (por ejemplo: piloto, produccion, monteagudo)
// La app ya no trae una dirección de respaldo: sin estas variables no se conectaría a ninguna base. «eas update» no
// usa el bloque env de eas.json; además, app.config.js detiene la publicación si faltan.
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { problemasVariables } = require('./variables-base.cjs');

const carpeta = join(dirname(fileURLToPath(import.meta.url)), '..');
const perfil = process.argv[2];

// Los mismos archivos que lee Expo al publicar (eas update exporta en modo producción), del que manda al que menos.
export const ARCHIVOS_ENV = ['.env.production.local', '.env.local', '.env.production', '.env'];

/** Variables de los archivos .env* de `dir` (como Expo: el primero que la tiene manda); las del entorno mandan sobre todos. */
export function leerEnv(dir = carpeta, entorno = process.env) {
  const valores = {};
  for (const nombre of [...ARCHIVOS_ENV].reverse()) {
    const ruta = join(dir, nombre);
    if (!existsSync(ruta)) continue;
    for (const linea of readFileSync(ruta, 'utf8').split('\n')) {
      const m = linea.match(/^\s*(?:export\s+)?([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
      if (m) valores[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2');
    }
  }
  return { ...valores, ...entorno };
}

export function verificar(env, eas, perfilElegido) {
  const errores = problemasVariables(env);
  const url = (env.EXPO_PUBLIC_SUPABASE_URL ?? '').trim();
  const clave = (env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '').trim();
  const perfilEas = eas?.build?.[perfilElegido];
  if (!perfilElegido || !perfilEas) {
    errores.push(`Indique un perfil de eas.json: ${Object.keys(eas?.build ?? {}).join(', ')}.`);
    return errores;
  }
  const urlPerfil = perfilEas.env?.EXPO_PUBLIC_SUPABASE_URL;
  const clavePerfil = perfilEas.env?.EXPO_PUBLIC_SUPABASE_ANON_KEY;
  if (!urlPerfil) errores.push(`El perfil «${perfilElegido}» de eas.json no tiene EXPO_PUBLIC_SUPABASE_URL.`);
  else if (url && url !== urlPerfil) {
    errores.push(`La dirección (${url}) no es la del perfil «${perfilElegido}» (${urlPerfil}): publicaría a los choferes de otra base.`);
  }
  if (!clavePerfil) errores.push(`El perfil «${perfilElegido}» de eas.json no tiene EXPO_PUBLIC_SUPABASE_ANON_KEY.`);
  else if (clave && clave !== clavePerfil) {
    errores.push(`La clave pública no es la del perfil «${perfilElegido}»: la app no podría entrar a su base (o entraría a otra).`);
  }
  return errores;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const eas = JSON.parse(readFileSync(join(carpeta, 'eas.json'), 'utf8'));
  const env = leerEnv();
  const errores = verificar(env, eas, perfil);
  if (errores.length) {
    for (const e of errores) console.error(`✘ ${e}`);
    console.error('No se publicó nada.');
    process.exit(1);
  }
  console.log(`✔ App del chofer: base del perfil «${perfil}» (${env.EXPO_PUBLIC_SUPABASE_URL}).`);
}
