// Partes comunes de los controles automáticos (scripts/controles/*.mjs). Solo lee archivos y git: no se conecta a
// ninguna base ni cambia nada.
import { execFileSync } from 'node:child_process';
import { realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

/** Raíz del repositorio. */
export const RAIZ = join(dirname(fileURLToPath(import.meta.url)), '..', '..');

/** true si el archivo que llama es el que se ejecutó con «node archivo.mjs» (y no uno importado por una prueba). */
export function esPrincipal(urlDelModulo) {
  if (!process.argv[1]) return false;
  try {
    return realpathSync(process.argv[1]) === realpathSync(fileURLToPath(urlDelModulo));
  } catch {
    return false;
  }
}

/**
 * Referencia base contra la que se compara: «--base X», el primer argumento suelto, la variable BASE_REF o origin/main.
 * Devuelve null si la base es un SHA de ceros (GitHub lo manda así cuando no hay commit anterior): no hay con qué comparar.
 */
export function leerBase(argv = process.argv.slice(2), env = process.env) {
  let base = null;
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--base') base = argv[++i];
    else if (argv[i].startsWith('--base=')) base = argv[i].slice(7);
    else if (!argv[i].startsWith('--') && base === null) base = argv[i];
  }
  base = base || env.BASE_REF || 'origin/main';
  return /^0+$/.test(base) ? null : base;
}

function git(raiz, args) {
  return execFileSync('git', ['-C', raiz, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024 });
}

/**
 * Archivos que cambiaron en las carpetas dadas desde el punto en que la rama se separó de la base (como «base...HEAD»),
 * contando también lo que todavía no se guardó en un commit (para poder correrlo en la computadora antes de subir).
 * Devuelve [{ estado: 'A'|'M'|'D'|'R'|'C'|'T', ruta, anterior? }].
 */
export function cambiosDesde(base, carpetas, raiz = RAIZ) {
  try {
    git(raiz, ['rev-parse', '--verify', '--quiet', `${base}^{commit}`]);
  } catch {
    throw new Error(
      `No encuentro la referencia base «${base}» en git. En el CI hace falta «fetch-depth: 0» en actions/checkout ` +
        `(o un «git fetch origin main»); en su computadora, corra «git fetch origin» o indique otra base con --base.`,
    );
  }
  const desde = git(raiz, ['merge-base', base, 'HEAD']).trim();
  const salida = git(raiz, ['diff', '--name-status', '-z', '-M', desde, '--', ...carpetas]);
  const partes = salida.split('\0').filter((p) => p !== '');
  const cambios = [];
  for (let i = 0; i < partes.length; ) {
    const codigo = partes[i++];
    const estado = codigo[0];
    if (estado === 'R' || estado === 'C') {
      const anterior = partes[i++];
      const ruta = partes[i++];
      cambios.push({ estado, ruta, anterior });
    } else {
      cambios.push({ estado, ruta: partes[i++] });
    }
  }
  // Archivos nuevos que git todavía no sigue (solo en la computadora; en el CI no hay).
  const nuevos = git(raiz, ['ls-files', '-z', '--others', '--exclude-standard', '--', ...carpetas]).split('\0').filter(Boolean);
  for (const ruta of nuevos) cambios.push({ estado: 'A', ruta });
  return cambios;
}

/** Número de línea (desde 1) de la posición i del texto. */
export function lineaDe(texto, i) {
  let n = 1;
  for (let k = 0; k < i && k < texto.length; k++) if (texto.charCodeAt(k) === 10) n++;
  return n;
}
