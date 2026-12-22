// Roles por pantalla (F0-C): quién la ve en el menú (evaluando el menú real con cada perfil y cada cargo) y qué control hace la pantalla.
// Uso: node scripts/inventario/roles.mjs [salida.json]
import fs from 'node:fs'; import path from 'node:path';
const raiz = process.env.RAIZ ?? path.resolve(import.meta.dirname, '../..');
const src = path.join(raiz, 'apps/despacho/src');
const { permisosDe, PERFILES } = await import(path.join(src, 'lib/perfiles.ts'));
const { gruposPara, gruposBuscador, ERP_GRUPOS } = await import(path.join(src, 'lib/menu.ts'));
const CARGOS = { gerente_general: 'Gerente General', jefe_adm_financiero: 'Jefe Adm. Financiero', auxiliar_adm: 'Auxiliar Adm.', despacho: 'Despacho (ERP)', comercial: 'Comercial (ERP)', contadora: 'Contadora' };
const quien = [...PERFILES.map((p) => [p.nombre, permisosDe([p.id])]), ...Object.entries(CARGOS).map(([c, n]) => [`Cargo ${n}`, permisosDe([], [], c)])];
/** Dirección del menú → perfiles y cargos que la ven. */
const menu = {};
for (const [nombre, p] of quien) {
  const grupos = [...gruposPara(p), ...(gruposBuscador ? gruposBuscador(p) : [])];
  for (const e of grupos.flatMap((g) => g.enlaces)) (menu[e.href] ??= new Set()).add(nombre);
  for (const e of ERP_GRUPOS.flatMap((g) => g.enlaces)) if (e.ver(p)) (menu[e.href] ??= new Set()).add(nombre);
}
/** Permiso del panel → perfiles que lo tienen. */
const flag = (f) => quien.filter(([, p]) => p[f] === true).map(([n]) => n);
const lista = []; const caminar = (d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); if (e.isDirectory()) caminar(p); else if (e.name === 'page.tsx') lista.push(p); } };
caminar(path.join(src, 'app'));
const app = path.join(src, 'app');
const NIEGA = /if \(((?:[^()]|\([^()]*\))*)\)\s*(?:\{\s*(?:const [^\n]*\n\s*)?)?(?=return\b|redirect\(|notFound\()/g;
/** Condiciones que niegan el acceso: `!permisos.x`, `!yo.x`, `!ve`, `!puedeCargar`, `permisos.soloClientesPropios`… */
const control = (f) => {
  const s = fs.readFileSync(f, 'utf8'), sal = new Set();
  for (const m of s.matchAll(NIEGA)) for (const x of m[1].matchAll(/(!?)\b(permisos|yo|ve|puede[A-Za-z]*|gestiona|es[A-Z][A-Za-z]*)\b(?:\.([a-zA-Z_]+))?/g)) {
    const nombre = x[3] ?? x[2];
    if ((x[1] && nombre !== 'permisos') || nombre === 'soloClientesPropios') sal.add(`${x[1]}${x[2]}${x[3] ? `.${x[3]}` : ''}`);
  }
  return [...sal];
};
const res = lista.map((f) => {
  const ruta = '/' + path.relative(app, path.dirname(f)).replace(/\([^)]*\)\/?/g, '').replace(/\/$/, '');
  const cand = Object.keys(menu).filter((h) => h === ruta || (h !== '/' && h !== '/erp' && ruta.startsWith(h + '/'))).sort((a, b) => b.length - a.length)[0];
  const propios = control(f); const deLayout = [];
  for (let d = path.dirname(f); d.startsWith(app); d = path.dirname(d)) { const l = path.join(d, 'layout.tsx'); if (fs.existsSync(l)) deLayout.push(...control(l)); }
  return { ruta, menu: cand ? [...menu[cand]] : [], entrada: cand ?? null, control: propios, layout: [...new Set(deLayout)] };
}).sort((a, b) => a.ruta.localeCompare(b.ruta));
const flags = {}; for (const k of Object.keys(quien[0][1])) if (typeof quien[0][1][k] === 'boolean') flags[k] = flag(k);
fs.writeFileSync(process.argv[2] ?? '/dev/stdout', JSON.stringify({ pantallas: res, flags }, null, 1));
console.error(`${res.filter((r) => r.control.length || r.layout.length).length} con control propio o de su grupo; ${res.filter((r) => !r.control.length && !r.layout.length).length} sin él`);
