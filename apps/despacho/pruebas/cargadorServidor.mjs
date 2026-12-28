// Cargador para abrir una página del panel como lo hace el servidor: los componentes 'use client' no se ejecutan, solo se
// les manda sus datos, y las acciones 'use server' son referencias. Así una prueba ve lo que React rechaza al enviarlos.
// Usa cargadorTsx.mjs para lo demás. La base se reemplaza por los datos de globalThis.basePrueba.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';
import * as tsx from './cargadorTsx.mjs';

const REACT = pathToFileURL(createRequire(import.meta.url).resolve('next/dist/compiled/react-server-dom-webpack/server.node.js')).href;
const NAVEGAR = pathToFileURL(createRequire(import.meta.url).resolve('next/dist/client/components/navigation.react-server.js')).href; // La versión del servidor: la otra crea contextos de React.
const cabeza = (texto) => texto.replace(/^(?:\s|\/\/[^\n]*\n|\/\*[\s\S]*?\*\/)*/, '').slice(0, 12);
const exportados = (texto) => [...texto.matchAll(/^export (?:async )?(?:function|const) (\w+)/gm)].map((m) => m[1]);
const BASE = `
  export const crearClienteServidor = async () => globalThis.basePrueba;
  export const lecturasDeLaPagina = () => ({ codigos: [] });
  export const hayLecturasFallidas = () => false;
  export const descarga = (generar) => generar;`;

export async function resolve(especificador, contexto, siguiente) {
  if (especificador === '@/lib/supabase/server') return { url: 'prueba:base', shortCircuit: true };
  if (especificador === 'next/navigation') return { url: NAVEGAR, shortCircuit: true };
  if (especificador === 'next/link') return { url: 'prueba:enlace', shortCircuit: true };
  // packages/shared importa sin extensión: la resuelve Next, no Node.
  if (/\/packages\/shared\/.*\.ts$/.test(contexto.parentURL ?? '') && especificador.startsWith('./')) {
    return { url: new URL(`${especificador}.ts`, contexto.parentURL).href, shortCircuit: true };
  }
  return tsx.resolve(especificador, contexto, siguiente);
}

const cliente = (id, nombres) => `import R from '${REACT}';
  const c = (n) => R.registerClientReference(() => { throw new Error('Es un componente de cliente'); }, ${JSON.stringify(id)}, n);
  export default c('default');
  ${nombres.map((n) => `export const ${n} = c('${n}');`).join('\n')}`;
const modulo = (source) => ({ format: 'module', source, shortCircuit: true });

export async function load(url, contexto, siguiente) {
  if (url === 'prueba:base') return modulo(BASE);
  if (url.endsWith('.css')) return modulo('');
  if (url === 'prueba:enlace') return modulo(cliente('next/link', []));
  if (url.startsWith('file:') && /\/src\/.*\.tsx?$/.test(url)) {
    const texto = readFileSync(fileURLToPath(url), 'utf8');
    const inicio = cabeza(texto);
    if (/^['"]use client/.test(inicio)) return modulo(cliente(url, exportados(texto)));
    if (/^['"]use server/.test(inicio)) {
      return modulo(`import R from '${REACT}';
        ${exportados(texto).map((n) => `export const ${n} = R.registerServerReference(async () => {}, ${JSON.stringify(url)}, '${n}');`).join('\n')}`);
    }
  }
  return tsx.load(url, contexto, siguiente);
}
