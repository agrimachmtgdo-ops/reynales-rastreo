// Inventario de pantallas (F0-C): por cada page.tsx, las tablas, funciones y depósitos que usa, siguiendo solo lo que importa de verdad.
// Uso: node scripts/inventario/pantallas.mjs [salida.json]
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
const raiz = process.env.RAIZ ?? path.resolve(import.meta.dirname, '../..');
const src = path.join(raiz, 'apps/despacho/src');
const ts = createRequire(path.join(raiz, 'apps/despacho/package.json'))('typescript');
const migraciones = path.join(raiz, 'supabase/migrations');
/** Nombres de funciones de la base: un texto igual a uno de ellos es una llamada hecha a través de un ayudante. */
const FUNCIONES = new Set(fs.readdirSync(migraciones).flatMap((m) => [...fs.readFileSync(path.join(migraciones, m), 'utf8').matchAll(/create (?:or replace )?function (?:public\.)?"?([a-z0-9_]{6,})"?\s*\(/gi)].map((x) => x[1])));
const archivos = new Map();
const resolver = (desde, m) => {
  const base = m.startsWith('@/') ? path.join(src, m.slice(2)) : m.startsWith('.') ? path.resolve(path.dirname(desde), m) : null;
  if (!base) return null;
  for (const s of ['', '.ts', '.tsx', '/index.ts', '/index.tsx']) if (fs.existsSync(base + s) && fs.statSync(base + s).isFile()) return base + s;
  return null;
};
/** Declaraciones de primer nivel de un archivo: qué nombres usa cada una y qué tablas o funciones de la base llama. */
function leer(f) {
  if (archivos.has(f)) return archivos.get(f);
  const s = ts.createSourceFile(f, fs.readFileSync(f, 'utf8'), ts.ScriptTarget.Latest, true, f.endsWith('x') ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  const info = { imports: new Map(), decl: new Map(), exporta: new Map(), estrellas: [] };
  archivos.set(f, info);
  const anotar = (nombre, nodo) => {
    const d = info.decl.get(nombre) ?? { usa: new Set(), base: new Set() };
    const ver = (n) => {
      if (ts.isIdentifier(n)) d.usa.add(n.text);
      if (ts.isStringLiteralLike(n) && n.text.includes('_') && FUNCIONES.has(n.text)) d.base.add(`F:${n.text}`);
      if (ts.isCallExpression(n) && ts.isPropertyAccessExpression(n.expression)) {
        const met = n.expression.name.text, a = n.arguments[0];
        if ((met === 'from' || met === 'rpc') && a) {
          const deposito = met === 'from' && n.expression.expression.getText(s).endsWith('.storage');
          const textos = ts.isStringLiteralLike(a) ? [a.text] : ts.isConditionalExpression(a) ? [a.whenTrue, a.whenFalse].filter(ts.isStringLiteralLike).map((x) => x.text) : [];
          for (const t of textos) d.base.add(`${deposito ? 'D' : met === 'rpc' ? 'F' : 'T'}:${t}`);
        }
      }
      ts.forEachChild(n, ver);
    };
    ver(nodo); info.decl.set(nombre, d);
  };
  for (const n of s.statements) {
    if (ts.isImportDeclaration(n) && !n.importClause?.isTypeOnly) {
      const r = resolver(f, n.moduleSpecifier.text); const c = n.importClause;
      if (!r || !c) continue;
      if (c.name) info.imports.set(c.name.text, [r, 'default']);
      const b = c.namedBindings;
      if (b && ts.isNamedImports(b)) for (const e of b.elements) if (!e.isTypeOnly) info.imports.set(e.name.text, [r, (e.propertyName ?? e.name).text]);
      if (b && ts.isNamespaceImport(b)) info.imports.set(b.name.text, [r, '*']);
    } else if (ts.isExportDeclaration(n)) {
      const r = n.moduleSpecifier ? resolver(f, n.moduleSpecifier.text) : null;
      if (!n.exportClause) { if (r) info.estrellas.push(r); }
      else if (ts.isNamedExports(n.exportClause)) for (const e of n.exportClause.elements) info.exporta.set(e.name.text, r ? [r, (e.propertyName ?? e.name).text] : [f, (e.propertyName ?? e.name).text]);
    } else if (ts.isVariableStatement(n)) for (const v of n.declarationList.declarations) {
      if (ts.isIdentifier(v.name)) anotar(v.name.text, v); else v.name.elements?.forEach((e) => e.name && ts.isIdentifier(e.name) && anotar(e.name.text, v));
    } else if (ts.isExportAssignment(n)) anotar('default', n);
    else if ((ts.isFunctionDeclaration(n) || ts.isClassDeclaration(n))) {
      const pred = n.modifiers?.some((m) => m.kind === ts.SyntaxKind.DefaultKeyword);
      const nombre = n.name?.text ?? 'default'; anotar(nombre, n);
      if (pred && nombre !== 'default') info.exporta.set('default', [f, nombre]);
    }
  }
  return info;
}
function seguir(f, nombre, vistos, sal) {
  const k = `${f}#${nombre}`; if (vistos.has(k)) return; vistos.add(k);
  const i = leer(f);
  if (nombre === '*') { for (const d of i.decl.keys()) seguir(f, d, vistos, sal); return; }
  if (!i.decl.has(nombre)) {
    if (i.exporta.has(nombre)) { const [g, n] = i.exporta.get(nombre); if (g !== f || n !== nombre) seguir(g, n, vistos, sal); }
    else if (i.imports.has(nombre)) seguir(...i.imports.get(nombre), vistos, sal);
    else for (const g of i.estrellas) seguir(g, nombre, vistos, sal);
    return;
  }
  const d = i.decl.get(nombre); for (const b of d.base) sal.add(b);
  for (const u of d.usa) { if (u !== nombre && i.decl.has(u)) seguir(f, u, vistos, sal); else if (i.imports.has(u)) seguir(...i.imports.get(u), vistos, sal); }
}
const lista = []; const caminar = (d) => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); if (e.isDirectory()) caminar(p); else if (e.name === 'page.tsx' || e.name === 'route.ts') lista.push(p); } };
caminar(path.join(src, 'app'));
const limpio = (t) => t.replace(/\s+/g, ' ').replace(/\{[^}]*\}/g, '…').trim();
const res = lista.map((f) => {
  const sal = new Set(), vistos = new Set(); const i = leer(f);
  for (const e of i.decl.keys()) if (['default', 'GET', 'POST'].includes(e) || i.exporta.get('default')?.[1] === e) seguir(f, e, vistos, sal);
  const t = fs.readFileSync(f, 'utf8'); const local = [...new Set([...vistos].map((x) => x.split('#')[0]))].filter((x) => path.dirname(x).startsWith(path.dirname(f)));
  const titulo = t.match(/titulo="([^"]+)"/)?.[1] ?? t.match(/<h1[^>]*>\s*([^<{]+)/)?.[1] ?? local.map((x) => fs.readFileSync(x, 'utf8').match(/<h1[^>]*>\s*([^<{]+)/)?.[1]).find(Boolean) ?? '';
  const doc = [...t.matchAll(/\/\*\*([\s\S]*?)\*\/\s*export default/g)].at(-1)?.[1]?.replace(/^\s*\*\s?/gm, ' ') ?? '';
  const rutas = [...new Set([...vistos].flatMap((x) => { const [g] = x.split('#'); return g === f || local.includes(g) ? [...fs.readFileSync(g, 'utf8').matchAll(/href=[{]?["'`](\/[a-z][a-z/-]*)/g)].map((m) => m[1].replace(/\/$/, '')) : []; }))];
  const de = (l) => [...sal].filter((x) => x.startsWith(l)).map((x) => x.slice(2)).sort();
  return { ruta: '/' + path.relative(path.join(src, 'app'), path.dirname(f)).replace(/\([^)]*\)\/?/g, '').replace(/\/$/, ''), tipo: f.endsWith('page.tsx') ? 'pantalla' : 'descarga', titulo: limpio(titulo), doc: limpio(doc), redirige: /^\s*(permanentR|r)edirect\(/m.test(t) && !/return\s*\(/.test(t), tablas: de('T:'), funciones: de('F:'), depositos: de('D:'), enlaces: rutas };
}).sort((a, b) => a.ruta.localeCompare(b.ruta));
fs.writeFileSync(process.argv[2] ?? '/dev/stdout', JSON.stringify(res, null, 1));
console.error(`${res.filter((x) => x.tipo === 'pantalla').length} pantallas, ${res.filter((x) => x.tipo === 'descarga').length} descargas`);
