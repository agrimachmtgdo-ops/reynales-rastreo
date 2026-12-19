#!/usr/bin/env node
// Control automático 3 · «Pantalla igual a base».
//
// Uso:
//   node scripts/controles/control-pantalla-base.mjs --limites limites-base.json   (a: largos de los formularios frente a la base)
//   node scripts/controles/control-pantalla-base.mjs --solo-manifiesto             (a, sin base: solo que el manifiesto apunte a algo que existe)
//   node scripts/controles/control-pantalla-base.mjs --errores                     (b: acciones del servidor que devuelven el error crudo)
//   (se pueden combinar: --solo-manifiesto --errores)
//
// a) Qué pasó: la nota de venta local aceptaba un conductor de 1 o 2 letras y la base la rechazaba con un error que el
//    usuario no entendía. limites-formularios.json lista campos de formulario ({archivo, campo, tabla, columna}); el CI,
//    después de aplicar todas las migraciones, lee de la base los largos permitidos (leer-limites-base.sql) y este control
//    compara: maxLength del formulario = máximo de la base; si la base exige un mínimo mayor que 1, minLength = ese mínimo
//    (si la base acepta vacío, el campo puede ser opcional: minLength 3 sin «required» está bien); si la base no acepta
//    vacío, el campo debe ser «required».
// b) Las acciones del servidor ('use server') no deben devolver ni lanzar el texto crudo del error de la base
//    (error.message): pasa por mensajeError(error) de '@/lib/errores', que lo traduce. Para un caso justificado, ponga en
//    esa línea (o en la de arriba) el comentario «// control-errores: permitido».
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { RAIZ, esPrincipal, lineaDe } from './comun.mjs';

// ── a) Largos de los formularios ──────────────────────────────────────────────────────────────────────────────────

/** Busca en un TSX los elementos con name="campo" y lee minLength, maxLength y required. */
export function camposEnTsx(tsx, campo) {
  const r = [];
  const re = new RegExp(`\\bname\\s*=\\s*(?:"${campo}"|'${campo}'|\\{\\s*['"\`]${campo}['"\`]\\s*\\})`, 'g');
  let m;
  while ((m = re.exec(tsx))) {
    const ini = tsx.lastIndexOf('<', m.index);
    if (ini < 0) continue;
    // Fin de la etiqueta: el primer «>» fuera de llaves y comillas.
    let nivel = 0;
    let comilla = null;
    let fin = -1;
    for (let i = ini + 1; i < tsx.length; i++) {
      const ch = tsx[i];
      if (comilla) { if (ch === comilla && tsx[i - 1] !== '\\') comilla = null; continue; }
      if (ch === '"' || ch === "'" || ch === '`') comilla = ch;
      else if (ch === '{') nivel++;
      else if (ch === '}') nivel--;
      else if (ch === '>' && nivel === 0) { fin = i; break; }
    }
    const etiqueta = tsx.slice(ini, fin < 0 ? m.index + m[0].length : fin + 1);
    const num = (attr) => {
      const x = new RegExp(`\\b${attr}\\s*=\\s*(?:\\{\\s*(\\d+)\\s*\\}|"(\\d+)"|'(\\d+)')`).exec(etiqueta);
      if (x) return Number(x[1] ?? x[2] ?? x[3]);
      return new RegExp(`\\b${attr}\\s*=`).test(etiqueta) ? 'no_literal' : null;
    };
    r.push({
      linea: lineaDe(tsx, m.index),
      elemento: /^<\s*([\w.]+)/.exec(etiqueta)?.[1] ?? '?',
      minLength: num('minLength'),
      maxLength: num('maxLength'),
      required: /\brequired(?!\s*=\s*\{\s*false\s*\})(?=[\s/>]|$)/.test(etiqueta),
    });
  }
  return r;
}

/** Lee limites-formularios.json. */
export function leerManifiesto(ruta = join(RAIZ, 'scripts/controles/limites-formularios.json')) {
  const j = JSON.parse(readFileSync(ruta, 'utf8'));
  return j.campos ?? j;
}

/** Encuentra el campo de una entrada del manifiesto; devuelve { campo } o { problema }. */
function ubicar(e, raiz) {
  const ruta = join(raiz, e.archivo);
  const quien = `${e.archivo} · campo «${e.campo}»`;
  if (!existsSync(ruta)) return { problema: `${quien}: el archivo no existe (¿se movió? actualice limites-formularios.json).` };
  const hallados = camposEnTsx(readFileSync(ruta, 'utf8'), e.campo);
  if (!hallados.length) return { problema: `${quien}: no hay ningún elemento con name="${e.campo}" (¿cambió el nombre? actualice limites-formularios.json).` };
  if (hallados.length > 1 && !e.aparicion) {
    return { problema: `${quien}: name="${e.campo}" aparece ${hallados.length} veces (líneas ${hallados.map((h) => h.linea).join(', ')}); indique cuál con "aparicion": 1, 2…` };
  }
  const campo = hallados[(e.aparicion ?? 1) - 1];
  if (!campo) return { problema: `${quien}: no hay aparición n.º ${e.aparicion} (solo ${hallados.length}).` };
  return { campo };
}

/** Modo sin base: que cada archivo y campo exista y que la tabla y la columna aparezcan en las migraciones. */
export function revisarManifiesto(manifiesto, raiz = RAIZ) {
  const problemas = [];
  const dirMig = join(raiz, 'supabase/migrations');
  const migraciones = readdirSync(dirMig).filter((n) => n.endsWith('.sql')).map((n) => readFileSync(join(dirMig, n), 'utf8'));
  for (const e of manifiesto) {
    for (const k of ['archivo', 'campo', 'tabla', 'columna']) if (!e[k]) problemas.push(`Entrada sin «${k}»: ${JSON.stringify(e)}`);
    if (!e.archivo || !e.campo || !e.tabla || !e.columna) continue;
    const u = ubicar(e, raiz);
    if (u.problema) problemas.push(u.problema);
    const reTabla = new RegExp(`(?:create\\s+table\\s+(?:if\\s+not\\s+exists\\s+)?|alter\\s+table\\s+(?:only\\s+)?(?:if\\s+exists\\s+)?)(?:public\\.)?${e.tabla}\\b`, 'i');
    const reCol = new RegExp(`\\b${e.columna}\\b`);
    if (!migraciones.some((t) => reTabla.test(t) && reCol.test(t))) {
      problemas.push(`${e.archivo} · campo «${e.campo}»: no encuentro la tabla ${e.tabla} con la columna ${e.columna} en supabase/migrations.`);
    }
  }
  return problemas;
}

/** Compara cada campo con la regla de la base. limites: {"tabla.columna": {min, max, acepta_vacio}}. */
export function revisarLimites(manifiesto, limites, raiz = RAIZ) {
  const problemas = [];
  for (const e of manifiesto) {
    const u = ubicar(e, raiz);
    if (u.problema) { problemas.push(u.problema); continue; }
    const c = u.campo;
    const clave = `${e.tabla}.${e.columna}`;
    const quien = `${e.archivo}:${c.linea} · campo «${e.campo}» (${clave})`;
    const b = limites[clave];
    if (!b) {
      problemas.push(`${quien}: la base no tiene regla de largo para ${clave} (ni check con length() ni varchar(n)). Revise tabla y columna en limites-formularios.json.`);
      continue;
    }
    if (c.maxLength === 'no_literal' || c.minLength === 'no_literal') {
      problemas.push(`${quien}: escriba minLength/maxLength como número fijo (maxLength={80}) para poder compararlo con la base.`);
      continue;
    }
    if (b.max != null && c.maxLength !== b.max) {
      problemas.push(
        c.maxLength == null
          ? `${quien}: falta maxLength={${b.max}}; la base acepta hasta ${b.max} caracteres y rechazaría un texto más largo.`
          : `${quien}: maxLength={${c.maxLength}} pero la base acepta hasta ${b.max}. Ponga maxLength={${b.max}}.`,
      );
    }
    if (b.min != null && b.min > 1 && c.minLength !== b.min) {
      problemas.push(
        c.minLength == null
          ? `${quien}: falta minLength={${b.min}}; la base exige al menos ${b.min} caracteres${b.acepta_vacio ? ' cuando se escribe algo (puede quedar vacío: no hace falta «required»)' : ''}.`
          : `${quien}: minLength={${c.minLength}} pero la base exige al menos ${b.min}. Ponga minLength={${b.min}}.`,
      );
    }
    if (b.acepta_vacio === false && !c.required && !e.opcional_en_pantalla) {
      problemas.push(`${quien}: la base no acepta este dato vacío; marque el campo como «required».`);
    }
  }
  return problemas;
}

// ── b) Errores crudos de la base en acciones del servidor ────────────────────────────────────────────────────────

/** Marca qué posiciones de un archivo TS son código (no comentario, no texto, no expresión regular). */
export function mascaraTs(ts) {
  const codigo = new Uint8Array(ts.length); // 1 = código
  const pila = []; // para ${ … } dentro de plantillas: guarda el nivel de llaves
  let llaves = 0;
  let i = 0;
  let previo = ''; // último carácter de código que no es espacio
  let palabraPrevia = '';
  const leerPlantilla = () => {
    // i está después de la comilla invertida (o de un «}» que cierra un ${…})
    while (i < ts.length) {
      if (ts[i] === '\\') { i += 2; continue; }
      if (ts[i] === '`') { i++; return; }
      if (ts[i] === '$' && ts[i + 1] === '{') { i += 2; pila.push(llaves); llaves++; return 'expr'; }
      i++;
    }
  };
  while (i < ts.length) {
    const ch = ts[i];
    if (ch === '/' && ts[i + 1] === '/') { while (i < ts.length && ts[i] !== '\n') i++; continue; }
    if (ch === '/' && ts[i + 1] === '*') { const f = ts.indexOf('*/', i + 2); i = f < 0 ? ts.length : f + 2; continue; }
    if (ch === "'" || ch === '"') {
      i++;
      while (i < ts.length && ts[i] !== ch && ts[i] !== '\n') i += ts[i] === '\\' ? 2 : 1;
      i++;
      previo = ch;
      continue;
    }
    if (ch === '`') { i++; leerPlantilla(); previo = '`'; continue; }
    if (ch === '}' && pila.length && llaves - 1 === pila[pila.length - 1]) {
      pila.pop(); llaves--; i++; leerPlantilla(); previo = '`'; continue;
    }
    if (ch === '/' && (previo === '' || /[(,=:[!&|?{};+\-*%<>~^]/.test(previo) || /^(return|typeof|case|in|of|throw|void|delete)$/.test(palabraPrevia))) {
      // Expresión regular literal.
      i++;
      let clase = false;
      while (i < ts.length && ts[i] !== '\n') {
        if (ts[i] === '\\') { i += 2; continue; }
        if (ts[i] === '[') clase = true;
        else if (ts[i] === ']') clase = false;
        else if (ts[i] === '/' && !clase) break;
        i++;
      }
      i++;
      while (/[a-z]/i.test(ts[i] ?? '')) i++;
      previo = '/';
      continue;
    }
    codigo[i] = 1;
    if (ch === '{') llaves++;
    else if (ch === '}') llaves--;
    if (/\S/.test(ch)) {
      if (/[\w$]/.test(ch)) {
        palabraPrevia = /[\w$]/.test(previo) ? palabraPrevia + ch : ch;
      } else palabraPrevia = '';
      previo = ch;
    }
    i++;
  }
  return codigo;
}

const MARCA_PERMITIDO = /\/\/\s*control-errores:\s*permitido/;
const ERROR_MSG = /(?<![\w$.])((?:[\w$]+\??\.)*(?:e|err|error|[\w$]*Error|[\w$]*error|fallo|falla))\s*\??\.\s*message\b/g;

/** Fin de la expresión que empieza en «desde» (después de return/throw o de redirect( ). */
function finExpresion(ts, codigo, desde) {
  let nivel = 0;
  for (let i = desde; i < ts.length; i++) {
    if (!codigo[i]) continue;
    const ch = ts[i];
    if (ch === '(' || ch === '[' || ch === '{') nivel++;
    else if (ch === ')' || ch === ']' || ch === '}') { if (nivel === 0) return i; nivel--; }
    else if (ch === ';' && nivel === 0) return i;
    else if (ch === '\n' && nivel === 0) {
      // Sin «;»: la sentencia sigue si la línea termina en operador o la siguiente empieza con uno.
      let a = i - 1;
      while (a > desde && (/\s/.test(ts[a]) || !codigo[a])) a--;
      let s = i + 1;
      while (s < ts.length && /\s/.test(ts[s])) s++;
      if (!/[(,=?:+\-*/&|[{.]/.test(ts[a]) && !/[.?:&|+\-*/)\]}]/.test(ts[s] ?? '')) return i;
    }
  }
  return ts.length;
}

/** Busca en una acción del servidor los error.message que se devuelven o lanzan sin pasar por mensajeError. */
export function revisarAccion(ts) {
  const codigo = mascaraTs(ts);
  const lineas = ts.split('\n');
  const tramos = [];
  const reInicio = /\b(return|throw)\b|\bredirect\s*\(/g;
  let m;
  while ((m = reInicio.exec(ts))) {
    if (!codigo[m.index]) continue;
    const desde = m.index + m[0].length;
    tramos.push([m.index, finExpresion(ts, codigo, desde)]);
  }
  // Llamadas a mensajeError( … ): lo que va adentro está bien.
  const envueltos = [];
  const reEnv = /\bmensajeError\s*\(/g;
  while ((m = reEnv.exec(ts))) {
    if (!codigo[m.index]) continue;
    let nivel = 0;
    for (let i = m.index + m[0].length - 1; i < ts.length; i++) {
      if (!codigo[i]) continue;
      if (ts[i] === '(') nivel++;
      else if (ts[i] === ')' && --nivel === 0) { envueltos.push([m.index, i]); break; }
    }
  }
  const hallazgos = [];
  const vistos = new Set();
  ERROR_MSG.lastIndex = 0;
  while ((m = ERROR_MSG.exec(ts))) {
    const i = m.index;
    if (!codigo[i]) continue; // en un comentario (o en un texto fijo, no en ${…})
    if (!tramos.some(([a, b]) => i > a && i < b)) continue;
    if (envueltos.some(([a, b]) => i > a && i < b)) continue;
    const resto = ts.slice(i + m[0].length);
    if (/^\s*\.\s*(includes|startsWith|endsWith|match|search|test)\s*\(/.test(resto)) continue; // solo pregunta qué dice
    if (/\.test\s*\(\s*$/.test(ts.slice(Math.max(0, i - 40), i))) continue; // /…/.test(error.message)
    const linea = lineaDe(ts, i);
    if (MARCA_PERMITIDO.test(lineas[linea - 1]) || (linea > 1 && MARCA_PERMITIDO.test(lineas[linea - 2]))) continue;
    if (vistos.has(linea)) continue;
    vistos.add(linea);
    hallazgos.push({ linea, texto: lineas[linea - 1].trim() });
  }
  return hallazgos;
}

function archivosTs(dir) {
  const r = [];
  for (const n of readdirSync(dir)) {
    if (n === 'node_modules' || n === '.next') continue;
    const p = join(dir, n);
    if (statSync(p).isDirectory()) r.push(...archivosTs(p));
    else if (/\.(ts|tsx|js|mjs)$/.test(n)) r.push(p);
  }
  return r;
}

/** Revisa todas las acciones del servidor de apps/despacho/src. Devuelve [{archivo, linea, texto}]. */
export function revisarErrores(raiz = RAIZ, carpeta = 'apps/despacho/src') {
  const hallazgos = [];
  for (const f of archivosTs(join(raiz, carpeta)).sort()) {
    const ts = readFileSync(f, 'utf8');
    if (!/(['"])use server\1/.test(ts)) continue;
    for (const h of revisarAccion(ts)) hallazgos.push({ archivo: relative(raiz, f), ...h });
  }
  return hallazgos;
}

/**
 * Pendientes conocidos (errores-pendientes.json): la Fase 0 corrigió los módulos de dinero (ERP, venta local, almacén);
 * en el resto quedan líneas antiguas que se irán corrigiendo. El control no deja crecer esa lista: falla si un archivo
 * tiene más líneas que las anotadas, o si aparece un archivo nuevo. Si un archivo baja, avisa para bajar su número.
 */
export function compararPendientes(hallazgos, pendientes = {}) {
  const cuenta = {};
  for (const h of hallazgos) cuenta[h.archivo] = (cuenta[h.archivo] ?? 0) + 1;
  const nuevos = hallazgos.filter((h) => (cuenta[h.archivo] ?? 0) > (pendientes[h.archivo] ?? 0));
  const bajaron = Object.entries(pendientes)
    .filter(([a, n]) => (cuenta[a] ?? 0) < n)
    .map(([a, n]) => ({ archivo: a, antes: n, ahora: cuenta[a] ?? 0 }));
  return { cuenta, nuevos, bajaron };
}

const RUTA_PENDIENTES = join(RAIZ, 'scripts/controles/errores-pendientes.json');

// ── Línea de comandos ────────────────────────────────────────────────────────────────────────────────────────────

if (esPrincipal(import.meta.url)) {
  const args = process.argv.slice(2);
  const iLim = args.indexOf('--limites');
  const rutaLimites = iLim >= 0 ? args[iLim + 1] : args.find((a) => a.startsWith('--limites='))?.slice(10);
  const soloManifiesto = args.includes('--solo-manifiesto');
  const errores = args.includes('--errores');
  if (!rutaLimites && !soloManifiesto && !errores) {
    console.error('Uso: control-pantalla-base.mjs --limites limites-base.json | --solo-manifiesto | --errores (se pueden combinar)');
    process.exit(64);
  }
  let falla = false;
  try {
    if (rutaLimites || soloManifiesto) {
      const manifiesto = leerManifiesto();
      const problemas = soloManifiesto ? revisarManifiesto(manifiesto) : [];
      if (rutaLimites) problemas.push(...revisarLimites(manifiesto, JSON.parse(readFileSync(rutaLimites, 'utf8'))));
      const que = rutaLimites ? 'largos del formulario frente a la base' : 'manifiesto (sin base)';
      if (problemas.length) {
        falla = true;
        console.error(`✘ Pantalla igual a base · ${que}: ${problemas.length} problema(s) en ${manifiesto.length} campos:\n`);
        for (const p of problemas) console.error(`  · ${p}\n`);
      } else console.log(`✔ Pantalla igual a base · ${que}: ${manifiesto.length} campos correctos.`);
    }
    if (errores) {
      const todos = revisarErrores();
      const pendientes = existsSync(RUTA_PENDIENTES) ? JSON.parse(readFileSync(RUTA_PENDIENTES, 'utf8')).archivos ?? {} : {};
      const { nuevos: hallazgos, bajaron } = compararPendientes(todos, pendientes);
      if (args.includes('--anotar-pendientes')) {
        const { cuenta } = compararPendientes(todos, {});
        const ordenado = Object.fromEntries(Object.entries(cuenta).sort(([a], [b]) => a.localeCompare(b)));
        console.log(JSON.stringify(ordenado, null, 2));
      }
      for (const b of bajaron) console.log(`ℹ ${b.archivo}: bajó de ${b.antes} a ${b.ahora} línea(s); baje su número en errores-pendientes.json.`);
      if (todos.length > hallazgos.length) console.log(`ℹ ${todos.length - hallazgos.length} línea(s) antiguas anotadas en errores-pendientes.json (se corrigen por módulo).`);
      if (hallazgos.length) {
        falla = true;
        const archivos = new Set(hallazgos.map((h) => h.archivo));
        console.error(`✘ Pantalla igual a base · errores: ${hallazgos.length} línea(s) en ${archivos.size} acción(es) del servidor devuelven el texto crudo de la base:\n`);
        for (const h of hallazgos) console.error(`  · ${h.archivo}:${h.linea} · ${h.texto}`);
        console.error(
          `\nUse mensajeError(error) de '@/lib/errores' (traduce permisos, duplicados y migraciones faltantes). ` +
            `Si un caso está justificado, agregue en esa línea el comentario «// control-errores: permitido».`,
        );
      } else console.log('✔ Pantalla igual a base · errores: ninguna línea nueva devuelve el error crudo de la base.');
    }
  } catch (e) {
    console.error(`✘ Pantalla igual a base: ${e.message}`);
    process.exit(1);
  }
  process.exit(falla ? 1 : 0);
}
