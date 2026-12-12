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
import { readFileSync, realpathSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

/** Nombres de los secretos del proyecto: un valor largo asignado a cualquiera de ellos se marca. */
const NOMBRES_SECRETOS = [
  'SUPABASE_SERVICE_ROLE_KEY', 'SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS', 'SUPABASE_ACCESS_TOKEN', 'SUPABASE_DB_PASSWORD',
  'D360_API_KEY', 'VAPID_PRIVATE_KEY', 'WHATSAPP_APP_SECRET', 'WHATSAPP_WEBHOOK_CLAVE', 'WHATSAPP_VERIFY_TOKEN',
  'WHATSAPP_TOKEN', 'ORS_API_KEY', 'GOOGLE_ROUTES_API_KEY', 'ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'DB_PASSWORD',
  'POSTGRES_PASSWORD',
].join('|');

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
  // Token de Meta (WhatsApp Cloud API / Graph): empieza con EAA y es largo. Los bordes evitan coincidir dentro de
  // un texto base64 largo (por ejemplo, una imagen incrustada en el código).
  { nombre: 'token de Meta (EAA…)', re: /(?<![A-Za-z0-9+/])EAA[A-Za-z0-9]{60,}(?![A-Za-z0-9+/=])/g },
  { nombre: 'token personal de Supabase (sbp_)', re: /\bsbp_[A-Za-z0-9_]{32,}/g },
  // OpenRouteService: las claves nuevas son base64 de {"org":… (eyJvcmciOi…); las antiguas, hexadecimal con el
  // prefijo de organización de ORS.
  { nombre: 'clave de OpenRouteService', re: /\b(?:eyJvcmciOi[A-Za-z0-9_=-]{20,}|5b3ce3597851110001cf6248[0-9a-f]{16,})/g },
  // 360dialog: la clave viaja en la cabecera «D360-API-KEY: <clave>» (así aparece en docs/WHATSAPP-COMERCIAL.md).
  {
    nombre: 'clave de 360dialog (cabecera D360-API-KEY)',
    re: /\bD360-API-KEY['"]?\s*[:=]\s*['"]?([A-Za-z0-9_-]{16,})/gi,
    valor: 1,
  },
  {
    nombre: 'valor asignado a un secreto del proyecto',
    re: new RegExp(`\\b(${NOMBRES_SECRETOS})['"]?\\s*[:=]\\s*['"]?([A-Za-z0-9_+/=.-]{16,})`, 'g'),
    valor: 2,
  },
  // Lo mismo en minúscula o en JSON ("service_role_key": "…"): se exige el valor entre comillas, para no marcar
  // código que solo nombra la variable (service_role_key: process.env.X).
  {
    nombre: 'valor asignado a un secreto del proyecto (JSON o minúscula)',
    re: new RegExp(`(?<![A-Za-z0-9])(${NOMBRES_SECRETOS})['"]?\\s*[:=]\\s*(['"])([^'"\\s]{16,})\\2`, 'gi'),
    valor: 3,
  },
  // Contraseñas de la base: suelen ser más cortas y con símbolos, por eso basta con 8 caracteres de cualquier tipo.
  // «postgres» (la base local de pruebas y del CI) y las variables (${…}, $VAR) no cuentan.
  {
    nombre: 'contraseña de la base asignada',
    re: /(?<![A-Za-z0-9])((?:SUPABASE_)?DB_PASSWORD|POSTGRES_PASSWORD)['"]?\s*[:=]\s*['"]?([^\s'"]{8,})/gi,
    valor: 2,
    omitir: (v) => v === 'postgres' || v.startsWith('$'),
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
    const marcados = []; // tramos [inicio, fin) ya informados en esta línea: un mismo secreto se informa una vez
    for (const regla of REGLAS) {
      for (const m of linea.matchAll(regla.re)) {
        const encontrado = m[0];
        if (regla.jwt && rolDelJwt(encontrado) === 'anon') continue; // clave pública antigua: no es secreta
        if (regla.valor && EJEMPLO.test(m[regla.valor])) continue;
        if (regla.omitir && regla.omitir(m[regla.valor])) continue;
        if (PERMITIDOS.some((p) => p.archivo === archivo && encontrado.includes(p.texto))) continue;
        const inicio = m.index;
        const fin = inicio + encontrado.length;
        if (marcados.some(([a, b]) => inicio < b && a < fin)) continue;
        marcados.push([inicio, fin]);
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

/** Revisa todos los archivos que git sigue en `raiz`. Devuelve cuántos archivos revisó, los hallazgos y las claves públicas. */
export function revisarRepositorio(raiz) {
  let archivos = 0;
  let publicas = 0;
  const hallazgos = [];
  for (const archivo of archivosDelRepositorio(raiz)) {
    let texto;
    try {
      texto = readFileSync(join(raiz, archivo), 'utf8');
    } catch {
      continue; // borrado en el árbol de trabajo
    }
    if (texto.includes('\0')) continue; // binario
    archivos++;
    publicas += (texto.match(/sb_publishable_[A-Za-z0-9_-]{10,}/g) ?? []).length;
    for (const h of revisarTexto(texto, archivo)) hallazgos.push({ archivo, ...h });
  }
  return { archivos, hallazgos, publicas };
}

function principal() {
  const raiz = fileURLToPath(new URL('..', import.meta.url));
  const { archivos, hallazgos, publicas } = revisarRepositorio(raiz);
  for (const h of hallazgos) console.error(`✘ ${h.archivo}:${h.linea} · ${h.regla} (${h.muestra})`);
  if (archivos === 0) {
    // Una guardia que no revisó nada no puede dar «ok».
    console.error(`✘ Guardia de secretos: no revisó ningún archivo en ${raiz} (¿git ls-files vacío o fuera del repositorio?).`);
    process.exit(1);
  }
  if (hallazgos.length > 0) {
    console.error(`\nGuardia de secretos: ${hallazgos.length} posible(s) secreto(s) en ${archivos} archivo(s) revisado(s). Quítelo(s) del código,`
      + ' use variables de entorno o secretos de Supabase, y cambie (rote) la clave en el servicio: el repositorio es público.');
    process.exit(1);
  }
  console.log(`ok - guardia de secretos: ${archivos} archivo(s) revisado(s), sin secretos`
    + ` (${publicas} clave(s) pública(s) sb_publishable_, que no son secretas)`);
}

/** ¿Este archivo es el programa que se está corriendo? Se comparan las rutas reales (sin enlaces simbólicos) de los dos lados. */
function esProgramaPrincipal() {
  if (!process.argv[1]) return false;
  try {
    return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]);
  } catch {
    return false;
  }
}

if (esProgramaPrincipal()) principal();
