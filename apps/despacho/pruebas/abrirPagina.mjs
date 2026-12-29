// Arma una página del panel como el servidor y escribe { errores, contenido }. Lo llaman las pruebas en un proceso aparte,
// porque React del servidor necesita «--conditions=react-server».
// Entrada (JSON): { pagina: ruta desde src/app, parametros, ruta?: { id } de una página [id], tablas: [{ tabla, si?, datos, fallaDesde? }], funciones: { nombre: datos } }
// Con una descarga (pagina termina en route.ts) escribe { estado, tipo, cuerpo en base64 }. `fallaDesde`: la página que empieza en esa fila falla.
import { register } from 'node:module';
import { readFileSync } from 'node:fs';
import { Writable } from 'node:stream';

const { pagina, parametros, ruta = {}, tablas, funciones } = JSON.parse(readFileSync(0, 'utf8'));

/**
 * Consulta simulada: `si` son textos que deben aparecer en la consulta para elegir esa respuesta. Como la base real, entrega
 * hasta 1.000 filas por consulta (max_rows), respeta range y limit, y no responde si `in` lleva más de 250 valores (414).
 */
function consulta(respuesta, falla = () => null) {
  let hecha = '', desde = 0, hasta = 999, larga = false;
  const q = new Proxy({}, { get: (_, metodo) => {
    if (metodo === 'then') {
      if (larga) return (listo) => listo({ data: null, error: { message: 'URI too long' } });
      const datos = respuesta(hecha);
      if (falla(hecha) != null && desde >= falla(hecha)) return (listo) => listo({ data: null, error: { message: 'canceling statement due to statement timeout', code: '57014' } });
      return (listo) => listo({ data: Array.isArray(datos) ? datos.slice(desde, Math.min(hasta + 1, desde + 1000)) : datos ?? null, error: null, ...(Array.isArray(datos) ? { count: datos.length } : {}) });
    }
    return (...args) => {
      if (metodo === 'range') [desde, hasta] = args;
      if (metodo === 'limit') hasta = desde + args[0] - 1;
      if (metodo === 'in' && args[1].length > 250) larga = true;
      hecha += `${String(metodo)}(${args.map(String).join(',')})`;
      return q;
    };
  } });
  return q;
}
globalThis.basePrueba = {
  from: (tabla) => {
    const elegida = (hecha) => tablas.find((t) => t.tabla === tabla && (t.si ?? []).every((x) => hecha.includes(x)));
    return consulta((hecha) => elegida(hecha)?.datos, (hecha) => elegida(hecha)?.fallaDesde);
  },
  // Una función puede responder distinto según sus parámetros, o fallar: { casos: [{ si: { p_x: 1 }, datos | error }] }.
  rpc: (nombre, parametros = {}) => {
    const f = funciones[nombre];
    if (!f?.casos) return consulta(() => f);
    const c = f.casos.find((x) => Object.entries(x.si ?? {}).every(([k, v]) => parametros[k] === v));
    return Promise.resolve({ data: c?.datos ?? null, error: c?.error ?? null });
  },
  auth: {
    getUser: async () => ({ data: { user: { id: '00000000-0000-4000-8000-0000000000ff' } } }),
    getClaims: async () => ({ data: { claims: { sub: '00000000-0000-4000-8000-0000000000ff' } } }),
  },
};

register('./cargadorServidor.mjs', import.meta.url);
if (pagina.endsWith('route.ts')) {
  const { GET } = await import(new URL(`../src/app/${pagina}`, import.meta.url).href);
  const r = await GET(new Request(`http://panel/descarga?${new URLSearchParams(parametros)}`), { params: Promise.resolve(ruta) });
  process.stdout.write(JSON.stringify({ estado: r.status, tipo: r.headers.get('Content-Type'), cuerpo: Buffer.from(await r.arrayBuffer()).toString('base64') }));
} else {
const { createElement } = await import('react');
const { default: { renderToPipeableStream } } = await import('next/dist/compiled/react-server-dom-webpack/server.node.js');
const { default: Pagina } = await import(new URL(`../src/app/${pagina}`, import.meta.url).href);

const errores = [];
let contenido = '';
const componentes = new Proxy({}, { get: (_, id) => ({ id, name: String(id).split('#')[1] ?? 'default', chunks: [] }) });
const salida = new Writable({ write(trozo, _, listo) { contenido += trozo; listo(); } });
salida.on('finish', () => process.stdout.write(JSON.stringify({ errores, contenido })));
renderToPipeableStream(createElement(Pagina, { params: Promise.resolve(ruta), searchParams: Promise.resolve(parametros) }), componentes, {
  onError: (e) => { errores.push(String(e?.message ?? e)); },
}).pipe(salida);
}
