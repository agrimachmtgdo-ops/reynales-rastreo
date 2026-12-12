// Antes de publicar una actualización a distancia de la app del chofer: comprueba que la dirección y la clave pública
// de la base estén puestas y que sean las del perfil de eas.json al que se publica.
// Uso: node scripts/verificar-entorno.mjs <perfil>     (por ejemplo: piloto, produccion, monteagudo)
// La app ya no trae una dirección de respaldo: sin estas variables no se conectaría a ninguna base.
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const carpeta = join(dirname(fileURLToPath(import.meta.url)), '..');
const perfil = process.argv[2];

/** Variables de .env y .env.local (las mismas que lee Expo al publicar); las del entorno mandan. */
function leerEnv() {
  const valores = {};
  for (const nombre of ['.env', '.env.local']) {
    const ruta = join(carpeta, nombre);
    if (!existsSync(ruta)) continue;
    for (const linea of readFileSync(ruta, 'utf8').split('\n')) {
      const m = linea.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
      if (m) valores[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2');
    }
  }
  return { ...valores, ...process.env };
}

export function verificar(env, eas, perfilElegido) {
  const errores = [];
  const url = env.EXPO_PUBLIC_SUPABASE_URL ?? '';
  const clave = env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '';
  if (!/^https:\/\/[a-z0-9.-]+$/.test(url)) errores.push('Falta EXPO_PUBLIC_SUPABASE_URL (https://<proyecto>.supabase.co).');
  if (!clave) errores.push('Falta EXPO_PUBLIC_SUPABASE_ANON_KEY (la clave pública de la base).');
  const perfilEas = eas?.build?.[perfilElegido];
  if (!perfilElegido || !perfilEas) {
    errores.push(`Indique un perfil de eas.json: ${Object.keys(eas?.build ?? {}).join(', ')}.`);
  } else {
    const esperada = perfilEas.env?.EXPO_PUBLIC_SUPABASE_URL;
    if (!esperada) errores.push(`El perfil «${perfilElegido}» de eas.json no tiene EXPO_PUBLIC_SUPABASE_URL.`);
    else if (url && url !== esperada) {
      errores.push(`La dirección (${url}) no es la del perfil «${perfilElegido}» (${esperada}): publicaría a los choferes de otra base.`);
    }
  }
  return errores;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const eas = JSON.parse(readFileSync(join(carpeta, 'eas.json'), 'utf8'));
  const errores = verificar(leerEnv(), eas, perfil);
  if (errores.length) {
    for (const e of errores) console.error(`✘ ${e}`);
    console.error('No se publicó nada.');
    process.exit(1);
  }
  console.log(`✔ App del chofer: base del perfil «${perfil}» (${leerEnv().EXPO_PUBLIC_SUPABASE_URL}).`);
}
