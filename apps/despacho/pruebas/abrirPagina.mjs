// Arma una página del panel como el servidor y escribe { errores, contenido }. Lo llaman las pruebas en un proceso aparte,
// porque React del servidor necesita «--conditions=react-server».
// Entrada (JSON): { pagina: ruta desde src/app, parametros, tablas: [{ tabla, si?, datos }], funciones: { nombre: datos } }
import { register } from 'node:module';
import { readFileSync } from 'node:fs';
import { Writable } from 'node:stream';

const { pagina, parametros, tablas, funciones } = JSON.parse(readFileSync(0, 'utf8'));

/** Consulta simulada: `si` son textos que deben aparecer en la consulta para elegir esa respuesta. */
function consulta(tabla) {
  let hecha = '';
  const q = new Proxy({}, { get: (_, metodo) => {
    if (metodo === 'then') {
      const r = tablas.find((t) => t.tabla === tabla && (t.si ?? []).every((x) => hecha.includes(x)));
      return (listo) => listo({ data: r?.datos ?? null, error: null });
    }
    return (...args) => { hecha += `${String(metodo)}(${args.map(String).join(',')})`; return q; };
  } });
  return q;
}
globalThis.basePrueba = {
  from: consulta,
  // Una función puede responder distinto según sus parámetros, o fallar: { casos: [{ si: { p_x: 1 }, datos | error }] }.
  rpc: async (nombre, parametros = {}) => {
    const f = funciones[nombre];
    if (!f?.casos) return { data: f ?? null, error: null };
    const c = f.casos.find((x) => Object.entries(x.si ?? {}).every(([k, v]) => parametros[k] === v));
    return { data: c?.datos ?? null, error: c?.error ?? null };
  },
  auth: { getClaims: async () => ({ data: { claims: { sub: '00000000-0000-4000-8000-0000000000ff' } } }), getUser: async () => ({ data: { user: { id: '00000000-0000-4000-8000-0000000000ff' } } }) },
};

register('./cargadorServidor.mjs', import.meta.url);
const { createElement } = await import('react');
const { default: { renderToPipeableStream } } = await import('next/dist/compiled/react-server-dom-webpack/server.node.js');
const { default: Pagina } = await import(new URL(`../src/app/${pagina}`, import.meta.url).href);

const errores = [];
let contenido = '';
const componentes = new Proxy({}, { get: (_, id) => ({ id, name: String(id).split('#')[1] ?? 'default', chunks: [] }) });
const salida = new Writable({ write(trozo, _, listo) { contenido += trozo; listo(); } });
salida.on('finish', () => process.stdout.write(JSON.stringify({ errores, contenido })));
renderToPipeableStream(createElement(Pagina, { searchParams: Promise.resolve(parametros) }), componentes, {
  onError: (e) => { errores.push(String(e?.message ?? e)); },
}).pipe(salida);
