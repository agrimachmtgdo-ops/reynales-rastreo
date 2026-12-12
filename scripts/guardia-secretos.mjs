// Guardia de secretos (Fase 0 · parte A): falla si en el código guardado en git aparece una clave secreta.
// Uso: node scripts/guardia-secretos.mjs        (lo corre el CI en cada PR)
//
// Revisa TODOS los archivos que sigue git (no los ignorados como .env). El repositorio es público:
// una clave que llega a GitHub hay que darla por conocida y cambiarla (rotarla) en el servicio.
//
// Qué NO es secreto y se acepta: la clave pública de Supabase (sb_publishable_… o el JWT con rol «anon»),
// que viaja al navegador y a la app del chofer por diseño; su seguridad está en RLS y en las funciones.
//
// Para una excepción (por ejemplo, un dato de prueba que parece clave), agréguela a PERMITIDOS con su motivo.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

/** Cada regla: nombre legible y expresión. Las claves conocidas por su forma, más asignaciones a nombres de secretos. */
export const REGLAS = [
  { nombre: 'clave secreta de Supabase (sb_secret_)', re: /sb_secret_[A-Za-z0-9_-]{10,}/g },
  { nombre: 'JWT de Supabase que no es la clave pública', re: /eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g, jwt: true },
  { nombre: 'clave de Anthropic', re: /sk-ant-[A-Za-z0-9_-]{20,}/g },
  { nombre: 'clave de OpenAI', re: /\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{32,}/g },
  { nombre: 'clave de Google (AIza)', re: /AIza[0-9A-Za-z_-]{35}/g },
  { nombre: 'clave privada (PEM)', re: /-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----/g },
  { nombre: 'token de GitHub', re: /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})/g },
  { nombre: 'clave de AWS', re: /\bAKIA[0-9A-Z]{16}\b/g },
  { nombre: 'token de Slack', re: /\bxox[baprs]-[A-Za-z0-9-]{10,}/g },
  { nombre: 'clave de Stripe', re: /\b(?:sk|rk)_live_[A-Za-z0-9]{16,}/g },
  { nombre: 'contraseña en una dirección de base de datos', re: /postgres(?:ql)?:\/\/[^:\s/'"]+:([^@\s'"]{6,})@(?!localhost|127\.0\.0\.1)/g },
  { nombre: 'secreto escrito en una migración (vault.create_secret con texto fijo)', re: /create_secret\(\s*'[^']{16,}'/g },
  {
    nombre: 'valor asignado a un secreto del proyecto',
    re: /\b(SUPABASE_SERVICE_ROLE_KEY|SERVICE_ROLE_KEY|SUPABASE_SECRET_KEYS|D360_API_KEY|VAPID_PRIVATE_KEY|WHATSAPP_APP_SECRET|WHATSAPP_WEBHOOK_CLAVE|WHATSAPP_VERIFY_TOKEN|ORS_API_KEY|GOOGLE_ROUTES_API_KEY|ANTHROPIC_API_KEY|OPENAI_API_KEY|DB_PASSWORD|POSTGRES_PASSWORD)['"]?\s*[:=]\s*['"]?([A-Za-z0-9_+/=.-]{16,})/g,
    valor: 2,
  },
];

/** Valores de ejemplo que no son secretos (plantillas .env.example, documentación). */
const EJEMPLO = /^(x+|X+|\*+|.*(ejemplo|example|tu[-_]|your[-_]|placeholder|cambiar|changeme|aqui|aquí|<|\$\{).*)$/i;

/** Excepciones revisadas: { archivo, texto, motivo }. Hoy no hay ninguna. */
export const PERMITIDOS = [];

function rolDelJwt(token) {
  try {
    const carga = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'));
    return typeof carga.role === 'string' ? carga.role : null;
  } catch {
    return null;
  }
}

/** Revisa un texto y devuelve los hallazgos [{ linea, regla, muestra }]. La muestra va recortada (no se repite la clave). */
export function revisarTexto(texto, archivo = '') {
  const hallazgos = [];
  const lineas = texto.split('\n');
  lineas.forEach((linea, i) => {
    for (const regla of REGLAS) {
      for (const m of linea.matchAll(regla.re)) {
        const encontrado = m[0];
        if (regla.jwt && rolDelJwt(encontrado) === 'anon') continue; // clave pública antigua: no es secreta
        if (regla.valor && EJEMPLO.test(m[regla.valor])) continue;
        if (PERMITIDOS.some((p) => p.archivo === archivo && encontrado.includes(p.texto))) continue;
        hallazgos.push({ linea: i + 1, regla: regla.nombre, muestra: `${encontrado.slice(0, 12)}…` });
      }
    }
  });
  return hallazgos;
}

/** Archivos que git sigue, menos los que no tienen texto útil. */
function archivosDelRepositorio(raiz) {
  const salida = execFileSync('git', ['ls-files', '-z'], { cwd: raiz, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  return salida.split('\0').filter((a) => a && !/(^|\/)pnpm-lock\.yaml$|\.(png|jpe?g|gif|webp|ico|pdf|ttf|otf|woff2?|mp[34]|zip|gz)$/i.test(a));
}

function principal() {
  const raiz = fileURLToPath(new URL('..', import.meta.url));
  let total = 0;
  let publicas = 0;
  for (const archivo of archivosDelRepositorio(raiz)) {
    let texto;
    try {
      texto = readFileSync(join(raiz, archivo), 'utf8');
    } catch {
      continue; // borrado en el árbol de trabajo
    }
    if (texto.includes('\0')) continue; // binario
    publicas += (texto.match(/sb_publishable_[A-Za-z0-9_-]{10,}/g) ?? []).length;
    for (const h of revisarTexto(texto, archivo)) {
      total++;
      console.error(`✘ ${archivo}:${h.linea} · ${h.regla} (${h.muestra})`);
    }
  }
  if (total > 0) {
    console.error(`\nGuardia de secretos: ${total} posible(s) secreto(s). Quítelo(s) del código, use variables de entorno`
      + ' o secretos de Supabase, y cambie (rote) la clave en el servicio: el repositorio es público.');
    process.exit(1);
  }
  console.log(`ok - guardia de secretos: sin secretos (${publicas} clave(s) pública(s) sb_publishable_, que no son secretas)`);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) principal();
