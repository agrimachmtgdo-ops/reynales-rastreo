// Revisa la dirección y la clave pública de la base que la app del chofer lleva adentro (EXPO_PUBLIC_SUPABASE_URL y
// EXPO_PUBLIC_SUPABASE_ANON_KEY). Lo usan app.config.js (al publicar o compilar) y scripts/verificar-entorno.mjs.
// Devuelve la lista de problemas (vacía si todo está bien).
'use strict';

/** La clave pública: «sb_publishable_…» o la clave anon antigua (un JWT con role = anon). Nunca una secreta. */
function revisarClave(clave) {
  if (!clave) return 'Falta EXPO_PUBLIC_SUPABASE_ANON_KEY (la clave pública de la base: Supabase → Project Settings → API).';
  if (/^sb_secret_/.test(clave)) {
    return 'EXPO_PUBLIC_SUPABASE_ANON_KEY es una clave SECRETA (sb_secret_…): va dentro de la app y cualquiera la leería. Use la publishable.';
  }
  if (/^sb_publishable_[A-Za-z0-9_-]+$/.test(clave)) return null;
  const partes = clave.split('.');
  if (partes.length === 3 && /^eyJ/.test(clave)) {
    let rol;
    try {
      rol = JSON.parse(Buffer.from(partes[1].replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8')).role;
    } catch {
      rol = undefined;
    }
    if (rol === 'anon') return null;
    return `EXPO_PUBLIC_SUPABASE_ANON_KEY no es la clave pública (anon): su rol es «${rol ?? 'desconocido'}».`;
  }
  return 'EXPO_PUBLIC_SUPABASE_ANON_KEY no parece una clave pública de Supabase (sb_publishable_… o la clave anon).';
}

function problemasVariables(env) {
  const problemas = [];
  const url = (env.EXPO_PUBLIC_SUPABASE_URL ?? '').trim();
  const clave = (env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '').trim();
  if (!url) {
    problemas.push('Falta EXPO_PUBLIC_SUPABASE_URL (https://<proyecto>.supabase.co).');
  } else if (!/^https:\/\/[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(url)) {
    problemas.push(`EXPO_PUBLIC_SUPABASE_URL no es una dirección válida (https://<proyecto>.supabase.co, sin nada después): «${url}».`);
  }
  const problemaClave = revisarClave(clave);
  if (problemaClave) problemas.push(problemaClave);
  return problemas;
}

module.exports = { problemasVariables };
