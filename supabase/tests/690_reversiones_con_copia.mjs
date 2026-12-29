#!/usr/bin/env node
// Ninguna reversión borra sin copiar. Lee los archivos de supabase/revertir desde 20280813 (los de esta estabilización y todos los que vengan) y falla si uno:
//   · hace «drop table», «drop column» o «delete from» sin copiar antes esa tabla o columna al esquema «respaldos»;
//   · no va entero en una transacción (begin; … commit;), o escribe en una copia que pudo quedar de una reversión anterior;
//   · deja una copia sin RLS o sin quitar los permisos de los usuarios, o borra de forma que no se puede leer aquí (nombre armado al vuelo, truncate, cascade).
// Uso: node supabase/tests/690_reversiones_con_copia.mjs [archivo…]   (sin argumentos: todos)
import { readFileSync, readdirSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

/** Separa en sentencias sin partir los bloques $x$ … $x$ ni los textos, y quita los comentarios. */
export function sentencias(sql) {
  const lista = [];
  let s = '', i = 0;
  while (i < sql.length) {
    const d = /^\$[a-z_0-9]*\$/i.exec(sql.slice(i, i + 40));
    if (sql.startsWith('--', i)) { const f = sql.indexOf('\n', i); i = f < 0 ? sql.length : f; continue; }
    if (sql.startsWith('/*', i)) { i = sql.indexOf('*/', i) + 2; continue; }
    if (d) { const f = sql.indexOf(d[0], i + d[0].length) + d[0].length; s += sql.slice(i, f).replace(/--.*$/gm, ''); i = f; continue; }
    if (sql[i] === "'") { const m = /^'(?:[^']|'')*'/.exec(sql.slice(i))[0]; s += m; i += m.length; continue; }
    if (sql[i] === ';') { if (s.trim()) lista.push(s.trim()); s = ''; i++; continue; }
    s += sql[i++];
  }
  if (s.trim()) lista.push(s.trim());
  return lista;
}

const palabra = (t) => new RegExp(`(?<![a-z0-9_])${t}(?![a-z0-9_])`, 'i');
// Las migraciones cambian funciones con fragmentos $a$ … $a$: ese texto no se ejecuta aquí.
const sinFragmentos = (s) => s.replace(/\$a\$[\s\S]*?\$a\$/g, "''");

export function revisar(sql) {
  const males = [], antes = [], lista = sentencias(sql);
  const esCopia = (s) => /respaldos\.|pg_temp\.respaldar\s*\(/i.test(s) && !/^create (or replace )?function/i.test(s);
  const copiada = (tabla, columna) => antes.some((s) => esCopia(s) && palabra(tabla).test(s)
    && (!columna || palabra(columna).test(s) || new RegExp(`respaldar\\(\\s*'${tabla}'\\s*(,\\s*'(?:[^']|'')*'\\s*)?\\)|select \\*[^;]*${tabla}`, 'i').test(s)));
  if (!/^begin$/i.test(lista[0] ?? '') || !/^commit$/i.test(lista.at(-1) ?? '')) males.push('no va entera entre «begin;» y «commit;»: podría quedar a medias');
  if (lista.slice(1, -1).some((s) => /^(begin|commit|rollback)$/i.test(s))) males.push('corta la transacción por la mitad');
  for (const cruda of lista) {
    const s = sinFragmentos(cruda);
    if (!/^create (or replace )?function/i.test(s)) {
      const t = s.match(/drop\s+table\s+(?:if\s+exists\s+)?([^;']+)/gi) ?? [];
      for (const x of t) {
        if (/%/.test(x)) { males.push('borra una tabla con el nombre armado al vuelo: escríbalo'); continue; }
        if (/cascade/i.test(x)) males.push('usa «cascade»: borra sin decir qué');
        for (const n of x.replace(/drop\s+table\s+(if\s+exists\s+)?/i, '').replace(/cascade|restrict/gi, '').split(',')) {
          const tabla = n.trim().replace(/^public\./i, '').split(/\s/)[0];
          if (tabla && !copiada(tabla)) males.push(`borra la tabla ${tabla} sin copiarla antes`);
        }
      }
      for (const a of s.matchAll(/alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?(?:public\.)?([a-z0-9_%]+)([^;]*)/gi)) {
        for (const c of a[2].matchAll(/drop\s+column\s+(?:if\s+exists\s+)?([a-z0-9_%]+)/gi)) {
          if (/%/.test(a[1] + c[1])) males.push('quita una columna con el nombre armado al vuelo: escríbala');
          else if (!copiada(a[1], c[1])) males.push(`quita la columna ${a[1]}.${c[1]} sin copiarla antes`);
        }
      }
      for (const d of s.matchAll(/delete\s+from\s+(?:only\s+)?(?:public\.)?([a-z0-9_%]+)/gi)) {
        if (/%/.test(d[1])) { if (!esCopia(s)) males.push('borra filas de una tabla con el nombre armado al vuelo, sin copiarlas en el mismo bloque'); }
        else if (!copiada(d[1])) males.push(`borra filas de ${d[1]} sin copiarlas antes`);
      }
      if (/(^|[\s;'])truncate\s/i.test(s)) males.push('usa «truncate»');
    }
    if (/create\s+table\s+if\s+not\s+exists\s+respaldos\./i.test(cruda)) males.push('escribe en una copia que puede ser de una reversión anterior: use un nombre con fecha y hora');
    antes.push(s);
  }
  const todo = lista.join(';\n');
  if (/create\s+table\s+respaldos\./i.test(todo)) {
    if (!/enable row level security/i.test(todo)) males.push('deja la copia sin RLS');
    if (!/revoke all on [^;]*respaldos[^;]*authenticated/i.test(todo)) males.push('no quita los permisos de la copia a los usuarios');
  }
  return [...new Set(males)];
}

// El control se prueba a sí mismo: cada caso malo tiene que detectarse y el bueno, pasar.
const RESGUARDO = "create table respaldos.a_1 as select * from public.a; alter table respaldos.a_1 enable row level security; revoke all on respaldos.a_1 from public, anon, authenticated;";
const casos = [
  ['begin; drop table public.a; commit;', 'borra la tabla a'],
  [`begin; ${RESGUARDO} drop table public.a, public.b; commit;`, 'borra la tabla b'],
  [`begin; drop table public.a; ${RESGUARDO} commit;`, 'borra la tabla a'],
  ['begin; -- respaldos.a\ndrop table public.a; commit;', 'borra la tabla a'],
  [`begin; ${RESGUARDO} alter table public.c drop constraint x, drop column d; commit;`, 'quita la columna c.d'],
  [`begin; ${RESGUARDO.replaceAll('a_1', 'c_1').replace('* from public.a', 'id, otra from public.c')} alter table public.c drop column d; commit;`, 'quita la columna c.d'],
  ["begin; do $$ begin execute format('drop table public.%I', x); end $$; commit;", 'al vuelo'],
  ['begin; delete from public.a where b; commit;', 'borra filas de a'],
  [`${RESGUARDO} drop table public.a;`, 'begin'],
  [`begin; ${RESGUARDO.replace('table respaldos', 'table if not exists respaldos')} drop table public.a; commit;`, 'anterior'],
  ['begin; create table respaldos.a_1 as select * from public.a; drop table public.a; commit;', 'sin RLS'],
];
for (const [sql, espera] of casos) if (!revisar(sql).some((m) => m.includes(espera))) { console.error(`FALLÓ: el control no detecta «${espera}» en: ${sql}`); process.exit(1); }
const bien = revisar(`begin; ${RESGUARDO} drop table public.a; commit;`);
if (bien.length) { console.error('FALLÓ: el control rechaza una reversión correcta:', bien); process.exit(1); }

const carpeta = join(dirname(fileURLToPath(import.meta.url)), '..', 'revertir');
const archivos = process.argv.length > 2 ? process.argv.slice(2) : readdirSync(carpeta).filter((f) => f.endsWith('.sql') && f >= '20280813').sort().map((f) => join(carpeta, f));
let mal = 0;
for (const f of archivos) for (const m of revisar(readFileSync(f, 'utf8'))) { console.error(`FALLÓ: ${basename(f)} ${m}`); mal++; }
if (mal) process.exit(1);
console.log(`Reversiones con copia previa: correcto (${archivos.length} archivos, ${casos.length} casos que deben detectarse)`);
