// Cargador para las pruebas que necesitan componentes .tsx del panel (por ejemplo el PDF de la proforma).
// Node quita los tipos de los .ts, pero no entiende JSX ni el alias «@/». Este cargador:
//  * traduce «@/…» a apps/despacho/src/… y prueba las extensiones .ts, .tsx e index;
//  * reemplaza «server-only» por un módulo vacío (las pruebas corren fuera de Next);
//  * compila .ts y .tsx de src con TypeScript (ya está en las dependencias de desarrollo).
// Se registra desde la prueba con module.register('./cargadorTsx.mjs', import.meta.url).
import { existsSync, readFileSync, statSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import ts from 'typescript';

const SRC = fileURLToPath(new URL('../src/', import.meta.url));
const VACIO = 'data:text/javascript,export%20default%20%7B%7D%3B';

function probar(base) {
  for (const ext of ['', '.ts', '.tsx', '/index.ts', '/index.tsx']) {
    const ruta = base + ext;
    if (existsSync(ruta) && statSync(ruta).isFile()) return pathToFileURL(ruta).href;
  }
  return null;
}

export async function resolve(especificador, contexto, siguiente) {
  if (especificador === 'server-only') return { url: VACIO, shortCircuit: true };
  if (especificador.startsWith('@/')) {
    const url = probar(SRC + especificador.slice(2));
    if (url) return { url, shortCircuit: true };
  }
  const desdeSrc = contexto.parentURL?.startsWith(pathToFileURL(SRC).href);
  if (desdeSrc && (especificador.startsWith('./') || especificador.startsWith('../'))) {
    const url = probar(fileURLToPath(new URL(especificador, contexto.parentURL)));
    if (url) return { url, shortCircuit: true };
  }
  try {
    return await siguiente(especificador, contexto);
  } catch (error) {
    // Paquetes CommonJS sin «exports» (por ejemplo next/headers): Node pide la extensión.
    if (!especificador.startsWith('.') && !especificador.startsWith('/') && !especificador.endsWith('.js')) {
      return siguiente(`${especificador}.js`, contexto);
    }
    throw error;
  }
}

export async function load(url, contexto, siguiente) {
  if (url.startsWith(pathToFileURL(SRC).href) && /\.tsx?$/.test(url)) {
    const fuente = readFileSync(fileURLToPath(url), 'utf8');
    const { outputText } = ts.transpileModule(fuente, {
      fileName: fileURLToPath(url),
      compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022, jsx: ts.JsxEmit.ReactJSX, isolatedModules: true },
    });
    return { format: 'module', source: outputText, shortCircuit: true };
  }
  return siguiente(url, contexto);
}
