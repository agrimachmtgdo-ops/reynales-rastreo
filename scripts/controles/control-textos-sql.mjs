#!/usr/bin/env node
// Control automático 2 · «Textos fijos del SQL frente a valores reales».
//
// Uso:  node scripts/controles/control-textos-sql.mjs [--base origin/main]   (revisa lo nuevo o cambiado; falla si hay algo)
//       node scripts/controles/control-textos-sql.mjs --todos                (informe de TODO el historial; no falla)
//
// Qué pasó: vl_precios_lista filtraba «presentacion in ('saco_50','saco_40','big_bag_1200')», pero en la tabla productos
// esa columna es texto libre («Sacos de 50 kg», «Granel»…), así que la lista salió vacía en producción.
// valores-reales.json dice, por columna de texto libre, qué valores tiene la base de verdad y con qué función se
// convierte a código. Este control falla cuando una migración o una prueba SQL nueva o cambiada:
//   · compara esa columna (con =, <>, !=, in (…), not in (…), = any(array[…])) o le asigna un texto fijo que no es uno de
//     sus valores reales, salvo que la columna vaya envuelta en su función (presentacion_codigo(p.presentacion) in (…));
//   · inserta en esa columna (insert into productos (…) values (…)) un valor que no es real.
// Es un lector sencillo (expresiones regulares): se fija en la columna cuando la consulta es sobre productos; si la
// misma consulta usa otra tabla que también tiene una columna con ese nombre y no se puede saber cuál es, no la marca.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { RAIZ, cambiosDesde, esPrincipal, leerBase, lineaDe } from './comun.mjs';

const MIGRACIONES = 'supabase/migrations';
const PRUEBAS = 'supabase/tests';

/** Lee valores-reales.json: [{ tabla, columna, valores:Set, convertir_con }]. */
export function leerReglas(ruta = join(RAIZ, 'scripts/controles/valores-reales.json')) {
  const j = JSON.parse(readFileSync(ruta, 'utf8'));
  return Object.entries(j)
    .filter(([k]) => !k.startsWith('_'))
    .map(([k, v]) => {
      const [tabla, columna] = k.split('.');
      return { tabla, columna, valores: new Set(v.valores), convertir_con: v.convertir_con ?? null };
    });
}

/**
 * Quita los comentarios (los cambia por espacios, conserva las líneas) y marca qué posiciones están dentro de un texto
 * entre comillas simples. Lo que va entre $$ … $$ (cuerpos de funciones) se trata como código.
 */
export function prepararSql(sql) {
  const c = sql.split('');
  const enTexto = new Uint8Array(sql.length);
  let i = 0;
  while (i < sql.length) {
    const ch = sql[i];
    if (ch === '-' && sql[i + 1] === '-') {
      while (i < sql.length && sql[i] !== '\n') c[i++] = ' ';
    } else if (ch === '/' && sql[i + 1] === '*') {
      let nivel = 0;
      do {
        if (sql[i] === '/' && sql[i + 1] === '*') { nivel++; c[i] = c[i + 1] = ' '; i += 2; continue; }
        if (sql[i] === '*' && sql[i + 1] === '/') { nivel--; c[i] = c[i + 1] = ' '; i += 2; continue; }
        if (sql[i] !== '\n') c[i] = ' ';
        i++;
      } while (i < sql.length && nivel > 0);
    } else if (ch === "'") {
      enTexto[i++] = 1;
      while (i < sql.length) {
        enTexto[i] = 1;
        if (sql[i] === "'" && sql[i + 1] === "'") { enTexto[i + 1] = 1; i += 2; continue; }
        if (sql[i] === "'") { i++; break; }
        i++;
      }
    } else if (ch === '"') {
      i++;
      while (i < sql.length && sql[i] !== '"') i++;
      i++;
    } else i++;
  }
  return { codigo: c.join(''), enTexto };
}

/** Rangos [inicio, fin) de cada sentencia (separadas por «;» fuera de textos), también dentro de cuerpos $$. */
function sentencias(codigo, enTexto) {
  const r = [];
  let ini = 0;
  for (let i = 0; i < codigo.length; i++) if (codigo[i] === ';' && !enTexto[i]) { r.push([ini, i]); ini = i + 1; }
  r.push([ini, codigo.length]);
  return r;
}

/** Rangos de los cuerpos entre $etiqueta$ … $etiqueta$. */
function cuerposDolar(codigo, enTexto) {
  const r = [];
  const re = /\$([A-Za-z_][A-Za-z0-9_]*)?\$/g;
  let m;
  let abierto = null;
  while ((m = re.exec(codigo))) {
    if (enTexto[m.index]) continue;
    if (!abierto) abierto = { etiqueta: m[0], ini: m.index + m[0].length };
    else if (m[0] === abierto.etiqueta) { r.push([abierto.ini, m.index]); abierto = null; }
  }
  return r;
}

const rangoDe = (rangos, i) => rangos.find(([a, b]) => i >= a && i <= b) ?? null;
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const refTabla = (t) => new RegExp(`(?<![\\w.])(?:public\\.)?${esc(t)}(?![\\w])`, 'i');

/** Tablas (distintas de la dada) que en alguna migración tienen una columna con ese nombre. */
export function tablasConColumna(textos, columna, salvo) {
  const tablas = new Set();
  const col = new RegExp(`(?:^|[(,])\\s*${esc(columna)}\\s+[a-z]`, 'im');
  for (const t of textos) {
    const { codigo } = prepararSql(t);
    const reCrear = /create\s+table\s+(?:if\s+not\s+exists\s+)?(?:public\.)?([a-z_][a-z0-9_]*)\s*\(/gi;
    let m;
    while ((m = reCrear.exec(codigo))) {
      let nivel = 1;
      let i = reCrear.lastIndex;
      for (; i < codigo.length && nivel > 0; i++) {
        if (codigo[i] === '(') nivel++;
        else if (codigo[i] === ')') nivel--;
      }
      if (col.test(codigo.slice(reCrear.lastIndex, i))) tablas.add(m[1].toLowerCase());
    }
    const reAlter = new RegExp(
      `alter\\s+table\\s+(?:only\\s+)?(?:if\\s+exists\\s+)?(?:public\\.)?([a-z_][a-z0-9_]*)[^;]*?add\\s+(?:column\\s+)?(?:if\\s+not\\s+exists\\s+)?${esc(columna)}\\s`,
      'gi',
    );
    while ((m = reAlter.exec(codigo))) tablas.add(m[1].toLowerCase());
  }
  tablas.delete(salvo.toLowerCase());
  return tablas;
}

/**
 * ¿A qué tabla apunta «alias.columna»? Busca el alias en la sentencia y, si no está, en el cuerpo de la función:
 * «from productos pr», «join public.productos as pr», «v_prod public.productos%rowtype», «select … into v_prod from productos».
 * Devuelve 'si' (es la tabla), 'no' (es otra) o 'no_se'.
 */
function aliasEsTabla(alias, tabla, textos) {
  const a = alias.toLowerCase();
  if (a === tabla) return 'si';
  const t = esc(tabla);
  const A = esc(a);
  const deTabla = [
    new RegExp(`(?<![\\w.])(?:public\\.)?${t}\\s+(?:as\\s+)?${A}(?!\\w)`, 'i'),
    new RegExp(`(?<![\\w.])${A}\\s+(?:public\\.)?${t}%rowtype`, 'i'),
    new RegExp(`\\binto\\s+(?:strict\\s+)?${A}\\b[^;]*?\\bfrom\\s+(?:public\\.)?${t}(?!\\w)`, 'i'),
    new RegExp(`\\bfor\\s+${A}\\s+in\\s+select\\b[^;]*?\\bfrom\\s+(?:public\\.)?${t}(?!\\w)`, 'i'),
  ];
  const deOtra = [
    new RegExp(`\\b(?:from|join|update|into)\\s+(?:only\\s+)?(?:public\\.)?(?!${t}(?!\\w))[a-z_][a-z0-9_]*\\s+(?:as\\s+)?${A}(?!\\w)`, 'i'),
    new RegExp(`(?<![\\w.])${A}\\s+(?:public\\.)?(?!${t}%)[a-z_][a-z0-9_]*%rowtype`, 'i'),
  ];
  for (const texto of textos) {
    if (!texto) continue;
    if (deTabla.some((re) => re.test(texto))) return 'si';
    if (deOtra.some((re) => re.test(texto))) return 'no';
  }
  return 'no_se';
}

/** Textos entre comillas simples que empiezan dentro de sql[ini, fin). */
function literales(sql, enTexto, ini, fin) {
  const r = [];
  for (let i = ini; i < fin; i++) {
    if (sql[i] !== "'" || !enTexto[i] || (i > 0 && enTexto[i - 1])) continue; // solo la comilla que abre
    let j = i + 1;
    let v = '';
    while (j < sql.length) {
      if (sql[j] === "'" && sql[j + 1] === "'") { v += "'"; j += 2; continue; }
      if (sql[j] === "'") break;
      v += sql[j++];
    }
    r.push(v);
    i = j;
  }
  return r;
}

/** Cierra el paréntesis o corchete que abre en «abre»; devuelve la posición del cierre. */
function cierre(codigo, enTexto, abre) {
  const par = { '(': ')', '[': ']' }[codigo[abre]];
  let nivel = 0;
  for (let i = abre; i < codigo.length; i++) {
    if (enTexto[i]) continue;
    if (codigo[i] === '(' || codigo[i] === '[') nivel++;
    else if (codigo[i] === ')' || codigo[i] === ']') { nivel--; if (nivel === 0) return codigo[i] === par ? i : -1; }
  }
  return -1;
}

/** Divide «(a, b, f(c, d))» en sus partes de primer nivel. */
function partesTupla(sql, enTexto, ini, fin) {
  const partes = [];
  let nivel = 0;
  let desde = ini;
  for (let i = ini; i < fin; i++) {
    if (enTexto[i]) continue;
    if (sql[i] === '(' || sql[i] === '[') nivel++;
    else if (sql[i] === ')' || sql[i] === ']') nivel--;
    else if (sql[i] === ',' && nivel === 0) { partes.push(sql.slice(desde, i).trim()); desde = i + 1; }
  }
  partes.push(sql.slice(desde, fin).trim());
  return partes;
}

const textoDe = (s) => (/^'((?:[^']|'')*)'(?:::[a-z ]+)?$/i.test(s) ? s.replace(/^'((?:[^']|'')*)'.*$/s, '$1').replace(/''/g, "'") : null);

/**
 * Revisa un archivo SQL. Devuelve [{ linea, literal, motivo }].
 * otras: Set de tablas que también tienen una columna con el mismo nombre (para no confundirlas).
 */
export function revisarSql(sql, regla, otras = new Set()) {
  const { codigo, enTexto } = prepararSql(sql);
  const hallazgos = [];
  const sents = sentencias(codigo, enTexto);
  const cuerpos = cuerposDolar(codigo, enTexto);
  const { tabla, columna, valores, convertir_con } = regla;
  const refEsta = refTabla(tabla);
  const refOtras = [...otras].map(refTabla);
  const malo = (v) => v !== null && !valores.has(v);
  const anotar = (i, literal, motivo) => hallazgos.push({ linea: lineaDe(sql, i), literal, motivo });
  const reales = [...valores].map((v) => `'${v}'`).join(', ');
  const consejo = convertir_con
    ? `Use un valor real (${reales}) o compare el código: ${convertir_con}(${columna}) in ('saco_50', …).`
    : `Use un valor real (${reales}).`;

  // 1) Comparaciones y asignaciones con texto fijo.
  const reCol = new RegExp(`(?<![\\w$])${esc(columna)}(?!\\w)`, 'gi');
  let m;
  while ((m = reCol.exec(codigo))) {
    const fin = m.index + m[0].length;
    if (enTexto[m.index]) continue;
    // «alias.columna» (o «public.tabla.columna»): el alias va justo antes, separado por un punto.
    const previo = /([a-z_][a-z0-9_]*)\s*\.\s*$/i.exec(codigo.slice(Math.max(0, m.index - 80), m.index));
    const alias = previo ? previo[1] : null;
    const ini = previo ? m.index - previo[0].length : m.index;
    const escrito = codigo.slice(ini, fin).replace(/\s+/g, '');
    // Envuelta en su función de conversión: está bien.
    if (convertir_con && new RegExp(`${esc(convertir_con)}\\s*\\(\\s*$`, 'i').test(codigo.slice(Math.max(0, ini - 80), ini))) continue;
    const sent = rangoDe(sents, ini);
    const textoSent = codigo.slice(sent[0], sent[1]);
    const cuerpo = rangoDe(cuerpos, ini);
    let esLa;
    if (alias) {
      esLa = aliasEsTabla(alias, tabla.toLowerCase(), [textoSent, cuerpo ? codigo.slice(cuerpo[0], cuerpo[1]) : null]);
    } else {
      // Sin alias: solo si la sentencia usa esta tabla y ninguna otra que tenga una columna con el mismo nombre.
      esLa = refEsta.test(textoSent) ? (refOtras.some((re) => re.test(textoSent)) ? 'no_se' : 'si') : 'no';
    }
    if (esLa !== 'si') continue;

    const despues = codigo.slice(fin);
    const antes = codigo.slice(Math.max(0, ini - 300), ini);
    let x;
    if ((x = /^\s*(=|<>|!=)\s*(?=')/.exec(despues))) {
      const v = literales(sql, enTexto, fin + x[0].length, Math.min(sql.length, fin + x[0].length + 400))[0] ?? null;
      if (malo(v)) anotar(ini, v, `${escrito} ${x[1]} '${v}': «${v}» no es un valor real de ${tabla}.${columna}. ${consejo}`);
    } else if ((x = /^\s*(not\s+)?in\s*\(/i.exec(despues))) {
      const abre = fin + x[0].length - 1;
      const cierra = cierre(codigo, enTexto, abre);
      const lista = codigo.slice(abre + 1, cierra);
      if (cierra > 0 && !/\bselect\b/i.test(lista)) {
        const vs = literales(sql, enTexto, abre + 1, cierra).filter(malo);
        if (vs.length) anotar(ini, vs.join(', '), `${escrito} ${x[1] ? 'not in' : 'in'} (…'${vs.join("', '")}'…): no son valores reales de ${tabla}.${columna}. ${consejo}`);
      }
    } else if ((x = /^\s*(=|<>|!=)\s*(any|all)\s*\(\s*array\s*\[/i.exec(despues))) {
      const abre = fin + x[0].length - 1;
      const cierra = cierre(codigo, enTexto, abre);
      if (cierra > 0) {
        const vs = literales(sql, enTexto, abre + 1, cierra).filter(malo);
        if (vs.length) anotar(ini, vs.join(', '), `${escrito} ${x[1]} ${x[2]}(array[…'${vs.join("', '")}'…]): no son valores reales de ${tabla}.${columna}. ${consejo}`);
      }
    } else if ((x = /'((?:[^']|'')*)'\s*(=|<>|!=)\s*$/.exec(antes)) && enTexto[ini - (antes.length - x.index)]) {
      const v = x[1].replace(/''/g, "'");
      if (malo(v)) anotar(ini, v, `'${v}' ${x[2]} ${escrito}: «${v}» no es un valor real de ${tabla}.${columna}. ${consejo}`);
    }
  }

  // 2) insert into <tabla> (…, columna, …) values (…), (…)
  const reIns = new RegExp(`insert\\s+into\\s+(?:public\\.)?${esc(tabla)}\\s*\\(`, 'gi');
  while ((m = reIns.exec(codigo))) {
    if (enTexto[m.index]) continue;
    const abre = reIns.lastIndex - 1;
    const cierra = cierre(codigo, enTexto, abre);
    if (cierra < 0) continue;
    const cols = partesTupla(codigo, enTexto, abre + 1, cierra).map((c) => c.replace(/"/g, '').toLowerCase());
    const k = cols.indexOf(columna.toLowerCase());
    if (k < 0) continue;
    let i = cierra + 1;
    const val = /^\s*values\s*/i.exec(codigo.slice(i));
    if (!val) continue;
    i += val[0].length;
    while (codigo[i] === '(') {
      const c2 = cierre(codigo, enTexto, i);
      if (c2 < 0) break;
      const v = textoDe(partesTupla(sql, enTexto, i + 1, c2)[k] ?? '');
      if (malo(v)) anotar(i, v, `insert into ${tabla}: guarda '${v}' en ${columna}, que no es un valor real (la base tiene ${reales}). Use uno de esos para que la prueba se parezca a la base de verdad.`);
      const sig = /^\s*,\s*/.exec(codigo.slice(c2 + 1));
      if (!sig) break;
      i = c2 + 1 + sig[0].length;
    }
  }
  return hallazgos.sort((a, b) => a.linea - b.linea);
}

function sqlEn(carpeta) {
  const r = [];
  const recorrer = (d) => {
    for (const n of readdirSync(d)) {
      const p = join(d, n);
      if (statSync(p).isDirectory()) recorrer(p);
      else if (n.endsWith('.sql')) r.push(p);
    }
  };
  recorrer(carpeta);
  return r.sort();
}

/** Corre el control. todos=true: revisa todo el historial (informe). Devuelve { hallazgos: [{archivo, linea, …}], revisados }. */
export function controlar({ base, todos = false, raiz = RAIZ, reglas = leerReglas(join(raiz, 'scripts/controles/valores-reales.json')) }) {
  const migraciones = sqlEn(join(raiz, MIGRACIONES));
  let archivos;
  if (todos) archivos = [...migraciones, ...sqlEn(join(raiz, PRUEBAS))];
  else if (base === null) archivos = [];
  else {
    archivos = cambiosDesde(base, [MIGRACIONES, PRUEBAS], raiz)
      .filter((c) => c.estado !== 'D' && c.ruta.endsWith('.sql'))
      .map((c) => join(raiz, c.ruta));
  }
  const textosMig = migraciones.map((f) => readFileSync(f, 'utf8'));
  const hallazgos = [];
  for (const regla of reglas) {
    const otras = tablasConColumna(textosMig, regla.columna, regla.tabla);
    for (const f of archivos) {
      for (const h of revisarSql(readFileSync(f, 'utf8'), regla, otras)) hallazgos.push({ archivo: relative(raiz, f), ...h });
    }
  }
  return { hallazgos, revisados: archivos.length };
}

if (esPrincipal(import.meta.url)) {
  const todos = process.argv.includes('--todos');
  try {
    const base = todos ? null : leerBase(process.argv.slice(2).filter((a) => a !== '--todos'));
    const { hallazgos, revisados } = controlar({ base, todos });
    const que = todos ? `todo el historial (${revisados} archivos)` : `${revisados} archivo(s) SQL nuevos o cambiados frente a ${base ?? '—'}`;
    if (!hallazgos.length) {
      console.log(`✔ Textos fijos del SQL: revisé ${que}; ningún texto fijo distinto de los valores reales.`);
    } else {
      const salida = todos ? console.log : console.error;
      salida(`${todos ? 'Informe' : '✘'} Textos fijos del SQL: ${hallazgos.length} caso(s) en ${que}:\n`);
      for (const h of hallazgos) salida(`  · ${h.archivo}:${h.linea} · ${h.motivo}\n`);
      if (todos) console.log('(Modo --todos: es un informe; no falla por el historial ya aplicado.)');
      else {
        console.error('Los valores reales están en scripts/controles/valores-reales.json. Si la base cambió de verdad, actualícelo con los valores de producción.');
        process.exit(1);
      }
    }
  } catch (e) {
    console.error(`✘ Textos fijos del SQL: ${e.message}`);
    process.exit(1);
  }
}
