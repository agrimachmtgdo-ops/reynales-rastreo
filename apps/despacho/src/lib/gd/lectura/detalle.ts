/**
 * Los renglones de productos. Las columnas salen de los títulos, que en el modelo del SIN ocupan hasta tres renglones y dos idiomas. Se trabaja palabra
 * por palabra, porque la cantidad y su unidad pueden estar pegadas. La cuenta «cantidad × precio − descuento = importe» ayuda a elegir cuál número es
 * cuál, nunca a cambiarlo: si no da, se muestra lo leído y se avisa.
 */
import { cifra, llano, renglones, type LineaLeida, type Pagina, type Palabra, type Renglon } from './texto.ts';

type Clave = 'codigo' | 'cantidad' | 'unidad' | 'descripcion' | 'precio' | 'descuento' | 'importe';
export interface Columna { k: Clave; x0: number; x1: number }
const TITULOS: [Clave, RegExp][] = [['codigo', /^(COD(IGO)?\.?|NANDINA|PARTIDA)$/], ['cantidad', /^CANT/], ['unidad', /^(UNI(DAD(ES)?)?|UND|U\/?M)\.?$/], ['descripcion', /^(DESCRIPCION|DETALLE|CONCEPTO)/], ['precio', /^(PRECIO|P\.? ?\/?U(NIT)?\b)/], ['descuento', /^(DESCUENTO|DESC\.|DSCTO|DCTO)/], ['importe', /^(SUB|IMPORTE|TOTAL)/]];
const DE_TITULO = /^\(?(CODIGO|COD\.?|PRODUCTOS?|SERVICIOS?|\/|-|O|Y|DE|DEL|LA|N[°º]?|MEDIDA|UNITARIO|TOTAL|CODE|UNIT|OF|MEASUREMENT|MEASURE|VALUE|PRICE|AMOUNT|QUANTITY|DESCRIPTION|DISCOUNT|SUBTOTAL|TARIFF|USD|BS\.?|BOB|\$US\.?|DOLAR(ES)?|ESTADOUNIDENSES?|BOLIVIANOS)\)?$/;
const FIN = /^(SUB ?-?TOTAL|TOTAL|SON\b|MONTO|IMPORTE|DESCUENTO|COSTOS|GASTOS|DESGLOSE)/;
const NUMERICAS: Clave[] = ['cantidad', 'precio', 'descuento', 'importe'];
const centro = (x: { x0: number; x1: number }) => (x.x1 === Infinity ? x.x0 + 1e4 : (x.x0 + x.x1) / 2);
/** o: el texto del que salió. Dos palabras de un mismo texto del PDF nunca se separan por el ancho de su espacio, que es estimado. */
interface Trozo { t: string; x0: number; x1: number; o?: Palabra }

/** Cada palabra con su lugar. El texto de un PDF trae frases enteras: se reparte su ancho entre las letras. */
function palabras(r: Renglon): Trozo[] {
  return r.palabras.flatMap((p) => { const u = p.w / Math.max(1, p.t.length); return [...p.t.matchAll(/\S+/g)].map((m) => ({ t: m[0], x0: p.x + m.index * u, x1: p.x + (m.index + m[0].length) * u, o: p })); }).sort((a, b) => a.x0 - b.x0);
}
/** Frases: palabras a un espacio normal una de otra. */
function frases(ps: Trozo[], h: number): Trozo[] {
  const r: Trozo[] = []; for (const p of ps) { const u = r.at(-1); if (u && ((p.o && p.o === u.o) || p.x0 - u.x1 < h * 0.55)) { u.t += ` ${p.t}`; u.x1 = Math.max(u.x1, p.x1); u.o = p.o; } else r.push({ ...p }); } return r;
}

/** Los títulos: el renglón que dice «cantidad» y los de arriba y abajo que también son títulos. */
function titulos(rs: Renglon[]): { cols: Columna[]; hasta: number } | null {
  const esTitulo = (r: Renglon | undefined) => { const w = r ? palabras(r).map((x) => llano(x.t)).filter((x) => /[A-Z]{3}/.test(x) || /\d/.test(x) || TITULOS.some(([, re]) => re.test(x))) : []; return w.length > 0 && w.filter((x) => DE_TITULO.test(x) || TITULOS.some(([, re]) => re.test(x))).length >= w.length * 0.6 && !w.some((x) => /\d{2}/.test(x)); };
  for (let i = 0; i < rs.length; i++) {
    if (!palabras(rs[i]!).some((x) => /^CANT/.test(llano(x.t)))) continue;
    let a = i; let b = i; const cerca = (k: number) => Math.abs(rs[k]!.y - rs[i]!.y) < rs[i]!.h * 3.6; while (a > 0 && esTitulo(rs[a - 1]) && cerca(a - 1)) a--; while (b < rs.length - 1 && esTitulo(rs[b + 1]) && cerca(b + 1)) b++;
    const ps = rs.slice(a, b + 1).flatMap((r) => palabras(r).map((x) => ({ ...x, t: llano(x.t), y: r.y }))); const cols: Columna[] = []; const toca = (x: Trozo, c: Columna) => Math.min(x.x1, c.x1) - Math.max(x.x0, c.x0) > 0;
    const pega = (x: Trozo & { y: number }, c: Columna) => toca(x, c) || ps.some((z) => z.y === x.y && toca(z, c) && x.x0 - z.x1 >= 0 && x.x0 - z.x1 < rs[i]!.h * 0.5);
    for (const x of ps) {
      const k = TITULOS.find(([, re]) => re.test(x.t))?.[0]; if (!k) continue; const suya = cols.find((c) => pega(x, c));
      if (suya) { if (k === 'importe' && suya.k === 'precio') suya.k = 'importe'; suya.x1 = Math.max(suya.x1, x.x1); suya.x0 = Math.min(suya.x0, x.x0); } else if (!cols.some((c) => c.k === k)) cols.push({ k, x0: x.x0, x1: x.x1 }); else if (k === 'precio' && !cols.some((c) => c.k === 'importe')) cols.push({ k: 'importe', x0: x.x0, x1: x.x1 });
    }
    const suelto = ps.find((x) => /^UNITARIO/.test(x.t)); if (suelto && !cols.some((c) => c.k === 'precio')) cols.push({ k: 'precio', x0: suelto.x0, x1: suelto.x1 });
    // El resto del título, «DE MEDIDA» o «(Quantity)», dice hasta dónde llega la columna.
    for (const x of ps) if (!TITULOS.some(([, re]) => re.test(x.t))) { const c = cols.filter((z) => pega(x, z)); if (c.length === 1) { c[0]!.x0 = Math.min(c[0]!.x0, x.x0); c[0]!.x1 = Math.max(c[0]!.x1, x.x1); } }
    const hay = (k: Clave) => cols.some((c) => c.k === k);
    // El importe es siempre la última columna: si su título no se reconoció, es lo que esté a la derecha de todo.
    if (hay('precio') && !hay('importe')) cols.push({ k: 'importe', x0: Math.max(...cols.map((c) => c.x1)) + rs[i]!.h, x1: Infinity });
    if (hay('cantidad') && hay('descripcion') && (hay('precio') || hay('importe'))) return { cols: cols.sort((p, q) => centro(p) - centro(q)), hasta: b + 1 };
  }
  return null;
}

const decimales = (t: string) => /[.,](\d+)$/.exec(t)?.[1]?.length ?? 0;
type Elegidas = Partial<Record<Clave, Trozo>>;
/** ¿La cuenta da, contando que el precio impreso puede estar redondeado? */
function da(e: Elegidas, n: (x?: Trozo) => number | null): boolean {
  const q = n(e.cantidad); const p = n(e.precio); const i = n(e.importe); if (q === null || p === null || i === null) return false;
  return Math.abs(q * p - (n(e.descuento) ?? 0) - i) <= 0.0101 + Math.abs(q) * 0.5 * 10 ** -Math.max(2, decimales(e.precio!.t));
}
/** De los números de un renglón, cuál es cada uno: el más cercano a su título, en el mismo orden, y de preferencia los que hacen dar la cuenta. */
function elegir(nums: Trozo[], cols: Columna[], h: number, n: (x?: Trozo) => number | null): Elegidas | null {
  const orden = cols.filter((c) => NUMERICAS.includes(c.k)); const lejos = (x: Trozo, c: Columna) => Math.max(0, c.x0 - x.x1, x.x0 - c.x1); let mejor: Elegidas | null = null; let costo = Infinity;
  const probar = (i: number, desde: number, e: Elegidas, suma: number) => {
    if (suma >= costo) return;
    if (i === orden.length) { if (!e.importe || !(e.cantidad || e.precio)) return; const total = suma + (da(e, n) ? 0 : h * 30); if (total < costo) { costo = total; mejor = { ...e }; } return; }
    const c = orden[i]!; for (let j = desde; j < nums.length; j++) { const d = lejos(nums[j]!, c); if (d < h * 6) probar(i + 1, j + 1, { ...e, [c.k]: nums[j]! }, suma + d); }
    if (c.k !== 'importe') probar(i + 1, desde, e, suma + h * { cantidad: 14, precio: 12, descuento: 3 }[c.k as 'cantidad']);
  };
  probar(0, 0, {}, 0); return mejor;
}
/** Sin títulos que se puedan leer: solo se aceptan los números que cumplen la cuenta, con el importe a la derecha de todo. */
function deducir(nums: Trozo[], n: (x?: Trozo) => number | null): Elegidas | null {
  const importe = nums.at(-1); if (nums.length < 3 || !importe || !n(importe)) return null; const r: Elegidas[] = [];
  for (let a = 0; a < nums.length - 2; a++) for (let b = a + 1; b < nums.length - 1; b++) for (const descuento of [undefined, ...nums.slice(b + 1, -1)]) { const e: Elegidas = { cantidad: nums[a]!, precio: nums[b]!, importe, ...(descuento ? { descuento } : {}) }; if ((n(e.cantidad) ?? 0) > 0 && (n(e.precio) ?? 0) > 0 && da(e, n)) r.push(e); }
  return r.find((e) => e.descuento) ?? r.at(-1) ?? null;
}

type Textos = Record<'codigo' | 'unidad' | 'descripcion', string[]>;
/** Unidades del catálogo del SIN que usa una venta de este tipo: solo sirven para saber dónde termina la unidad cuando quedó pegada a la descripción. */
const UNIDAD = /^(TONELADAS? METRICAS?|TONELADAS?|KILOGRAMOS?|KILOS?|KGS?\.?|TM\.?|TN\.?|GRAMOS?|LIBRAS?|QUINTAL(ES)?|QQ|ARROBAS?|BOLSAS?|SACOS?|BIG BAGS?|CAJAS?|PIEZAS?|PAQUETES?|TAMBOR(ES)?|BIDON(ES)?|LITROS?|GALON(ES)?|METROS?( CUBICOS?)?|UNIDAD(ES)?( ?\((BIENES|SERVICIOS)\))?|GLOBAL|SERVICIOS?)(?=\s|$)/;
/** Parte una frase en dos por la letra n. */
const cortar = (x: Trozo, n: number): Trozo[] => { const c = x.x0 + ((x.x1 - x.x0) * n) / x.t.length; return [{ t: x.t.slice(0, n).trim(), x0: x.x0, x1: c }, { t: x.t.slice(n).trim(), x0: c, x1: x.x1 }]; };
const pareceCodigo = (t: string) => /\d/.test(t) && !/\s/.test(t) && t.length <= 24;
/** Las frases que quedan entre dos números son de las columnas de texto que hay entre ellos, en su orden. */
function repartir(fs: Trozo[], cols: Columna[], h: number, v: Textos): void {
  if (!fs.length || !cols.length) return; const pone = (c: Columna, x: Trozo) => v[c.k as keyof Textos].push(x.t);
  if (cols.length === 1) { for (const x of fs) pone(cols[0]!, x); return; }
  const [a, ...resto] = cols; const b = resto[0]!; const lejos = (x: Trozo, c: Columna) => Math.max(0, c.x0 - x.x1, x.x0 - c.x1); let xs = fs;
  if (a!.k === 'unidad' && b.k === 'descripcion') { const m = UNIDAD.exec(llano(xs[0]!.t)); if (m && m[0].length < xs[0]!.t.trim().length) xs = [...cortar(xs[0]!, m[0].length), ...xs.slice(1)]; }
  if (xs.length === 1) { const w = xs[0]!.t.split(' '); const u = (xs[0]!.x1 - xs[0]!.x0) / Math.max(1, xs[0]!.t.length); let x = xs[0]!.x0; const piezas = w.map((t) => { const p = { t, x0: x, x1: x + t.length * u }; x = p.x1 + u; return p; }); const corte = a!.k === 'codigo' && pareceCodigo(w[0]!) ? 1 : piezas.findIndex((p) => centro(p) > (a!.x1 + b.x0) / 2); const toca = (c: Columna) => lejos(xs[0]!, c) === 0;
    if (w.length > 1 && corte > 0 && toca(a!) && (toca(b) || a!.k === 'codigo')) xs = [piezas.slice(0, corte), piezas.slice(corte)].map((p) => ({ t: p.map((z) => z.t).join(' '), x0: p[0]!.x0, x1: p.at(-1)!.x1 })); else { pone(a!.k === 'codigo' ? (pareceCodigo(xs[0]!.t) || lejos(xs[0]!, a!) < lejos(xs[0]!, b) ? a! : b) : lejos(xs[0]!, a!) <= lejos(xs[0]!, b) ? a! : b, xs[0]!); return; } }
  let s = 1; let mejor = Infinity; for (let k = 1; k < xs.length; k++) { const c = xs.slice(0, k).reduce((t, x) => t + lejos(x, a!), 0) + xs.slice(k).reduce((t, x) => t + lejos(x, b), 0) * 0.3; if (c < mejor - 0.01) { mejor = c; s = k; } }
  for (const x of xs.slice(0, s)) pone(a!, x); repartir(xs.slice(s), resto, h, v);
}

/** Qué tan completo salió un detalle: sirve para elegir entre dos lecturas de la misma hoja, nunca para cambiar un número. */
export function puntaje(lineas: LineaLeida[], total: number | null): number {
  const bien = (l: LineaLeida) => l.cantidad !== null && l.precio !== null && l.importe !== null && Math.abs(l.cantidad * l.precio - l.descuento - l.importe) < 0.02; const suma = lineas.reduce((s, l) => s + (l.importe ?? 0), 0);
  return lineas.reduce((s, l) => s + (bien(l) ? 4 : -1) + (l.descripcion ? 1 : 0) + (l.unidad ? 1 : 0), 0) + (lineas.length && total !== null && Math.abs(suma - total) < 0.02 * lineas.length ? 10 : 0);
}
/** Dónde está la tabla de productos en la hoja: de sus títulos al primer total. */
export function zonaTabla(p: Pagina): { y0: number; y1: number; h: number } | null {
  const rs = renglones(p); const i = rs.findIndex((r) => /\bCANT/.test(llano(r.t))); if (i < 0) return null; const f = rs.findIndex((r, k) => k > i && /\b(SUB ?-?TOTAL|TOTAL)\b/.test(llano(r.t)) && cifra(r.celdas.at(-1)?.t, '.') !== null && Math.abs(r.y - rs[i]!.y) > rs[i]!.h * 3); if (f < 0) return null;
  return { y0: rs[i]!.y - rs[i]!.h * 1.6, y1: rs[f]!.y - rs[f]!.h * 0.35, h: rs[i]!.h };
}
export interface Detalle { lineas: LineaLeida[]; desde: number; hasta: number; cols: Columna[]; deducido: boolean }
/** previas: las columnas de la hoja anterior, para una segunda hoja que no repite los títulos. */
export function detalle(rs: Renglon[], decimal: ',' | '.', previas: Columna[] | null): Detalle | null {
  const t = titulos(rs); const n = (x?: Trozo) => cifra(x?.t, decimal); const numeros = (r: Renglon) => palabras(r).flatMap((x) => { const m = /^(\d[\d.,]*\d|\d)([\p{L}]{4,}.*)$/u.exec(x.t); if (!m) return [x]; const c = x.x0 + ((x.x1 - x.x0) * m[1]!.length) / x.t.length; return [{ t: m[1]!, x0: x.x0, x1: c }, { t: m[2]!, x0: c, x1: x.x1, o: x.o }]; });
  let cols = t?.cols ?? previas; let deducido = false; let desde = t?.hasta ?? 0; const termina = (r: Renglon) => FIN.test(llano(r.celdas[0]!.t)) || (r.celdas.length <= 3 && r.celdas.some((c) => /^(SUB ?-?TOTAL|TOTAL)\b/.test(llano(c.t))));
  const buscar = (r: Renglon) => { const ps = numeros(r); const ns = ps.filter((x) => n(x) !== null); return { ps, e: deducido || !cols ? deducir(ns, n) : porTitulos(ns, cols, r.h) }; };
  /** Si por los títulos la cuenta no da, se miran los demás números del renglón: valen solo si con ellos da exacta y la cantidad sigue en su lugar. */
  function porTitulos(ns: Trozo[], cs: Columna[], h: number): Elegidas | null {
    const e = elegir(ns, cs, h, n); if (e && da(e, n)) return e; const d = deducir(ns, n); const q = cs.find((c) => c.k === 'cantidad')!; return d && Math.max(0, q.x0 - d.cantidad!.x1, d.cantidad!.x0 - q.x1) < h * 6 ? d : e;
  }
  if (!t) { // desde el primer renglón que cumple la cuenta; con columnas de la hoja anterior, vale también lo que caiga en su lugar
    const seguro = (r: Renglon) => { if (termina(r)) return false; const ns = numeros(r).filter((x) => n(x) !== null); const e = (cols ? porTitulos(ns, cols, r.h) : null) ?? deducir(ns, n); const k = rs.indexOf(r); return !!e && da(e, n) && [rs[k - 1], r, rs[k + 1]].some((z) => z && Math.abs(z.y - r.y) < r.h * 1.7 && /\p{L}{3}/u.test(z.t)); };
    const i = rs.findIndex(seguro); if (i < 0) return null; desde = i; while (desde > 0 && i - desde < 3 && !termina(rs[desde - 1]!) && rs[desde]!.y - rs[desde - 1]!.y < rs[i]!.h * 1.35 && !/:/.test(rs[desde - 1]!.t)) desde--; if (!cols) deducido = true;
  }
  const cuerpo: { y: number; r: Renglon; ps: Trozo[]; e: Elegidas | null; v: Textos }[] = []; let j = desde;
  for (; j < rs.length; j++) { const r = rs[j]!; if (termina(r)) break; cuerpo.push({ y: r.y, r, ...buscar(r), v: { codigo: [], unidad: [], descripcion: [] } }); }
  const anclas = cuerpo.filter((x) => x.e); if (!anclas.length) return null;
  // Una columna sin título reconocido se ubica por los números que le tocaron.
  if (!deducido) for (const k of NUMERICAS) if (!cols!.some((c) => c.k === k)) { const m = anclas.map((x) => x.e![k]).find(Boolean); if (m) cols = [...cols!, { k, x0: m.x0, x1: m.x1 }].sort((a, b) => centro(a) - centro(b)); }
  const usadas = (e: Elegidas) => NUMERICAS.map((k) => e[k]).filter((x): x is Trozo => !!x).sort((a, b) => a.x0 - b.x0);
  if (deducido) { // sin títulos, las columnas de texto se ubican respecto de los números
    const m = (k: Clave) => anclas.map((x) => x.e![k]).filter((x): x is Trozo => !!x); cols = []; for (const k of NUMERICAS) { const xs = m(k); if (xs.length) cols.push({ k, x0: Math.min(...xs.map((x) => x.x0)), x1: Math.max(...xs.map((x) => x.x1)) }); }
    const q = m('cantidad')[0]!; const p = m('precio')[0]!; const entre = anclas.some((x) => frases(x.ps.filter((z) => z.x0 > x.e!.cantidad!.x1 && z.x1 < x.e!.precio!.x0 + 1), x.r.h).length > 1); const w = p.x0 - q.x1;
    cols.push({ k: 'codigo', x0: 0, x1: entre ? q.x0 : q.x0 * 0.25 }); if (entre) cols.push({ k: 'unidad', x0: q.x1, x1: q.x1 + w * 0.2 }, { k: 'descripcion', x0: q.x1 + w * 0.3, x1: p.x0 }); else cols.push({ k: 'descripcion', x0: q.x0 * 0.3, x1: q.x0 }, { k: 'unidad', x0: q.x1, x1: p.x0 }); cols.sort((a, b) => centro(a) - centro(b));
  }
  const C = cols!; const texto = C.filter((c) => !NUMERICAS.includes(c.k)); const vistas: Partial<Record<Clave, Trozo[]>> = {};
  for (const x of anclas) {
    const us = usadas(x.e!); const libres = x.ps.filter((z) => !us.includes(z) && !(n(z) !== null && us.some((u) => Math.abs(centro(u) - centro(z)) < 1))); const limites = [-Infinity, ...us.map(centro), Infinity];
    for (let k = 0; k + 1 < limites.length; k++) {
      const [a, b] = [limites[k]!, limites[k + 1]!]; const deTitulo = (u: Trozo | undefined) => C.find((c) => u && x.e![c.k] === u); const iz = deTitulo(us[k - 1]); const de = deTitulo(us[k]);
      const suyas = texto.filter((c) => (!iz || centro(c) > centro(iz)) && (!de || centro(c) < centro(de))); const antes = { codigo: x.v.codigo.length, unidad: x.v.unidad.length, descripcion: x.v.descripcion.length }; let fs = frases(libres.filter((z) => centro(z) > a && centro(z) < b), x.r.h);
      // Falta el título de la unidad o del código: la unidad se conoce por su nombre, y el código va antes de todo.
      if (iz?.k === 'cantidad' && !texto.some((c) => c.k === 'unidad') && fs[0]) { const m = UNIDAD.exec(llano(fs[0].t)); if (m) { const [u, resto] = cortar(fs[0], m[0].length); x.v.unidad.push(u!.t); (vistas.unidad ??= []).push(u!); fs = [...(resto!.t ? [resto!] : []), ...fs.slice(1)]; } }
      if (!iz && !texto.some((c) => c.k === 'codigo') && fs[0] && (fs.length + fs[0].t.split(' ').length > 2 || !suyas.some((c) => c.k === 'descripcion')) && pareceCodigo(fs[0].t.split(' ')[0]!)) { const [u, resto] = cortar(fs[0], fs[0].t.split(' ')[0]!.length); x.v.codigo.push(u!.t); fs = [...(resto!.t ? [resto!] : []), ...fs.slice(1)]; }
      repartir(fs, suyas, x.r.h, x.v);
      for (const c of ['codigo', 'unidad'] as const) if (x.v[c].length > antes[c]) { const f = fs.find((z) => z.t.startsWith(x.v[c][antes[c]]!)); if (f && x.v[c].slice(antes[c]).join(' ').length >= f.t.length) (vistas[c] ??= []).push(f); }
    }
  }
  // Los renglones de arriba o de abajo continúan un texto: es de la unidad o del código solo si cae debajo de ellos; si no, es de la descripción.
  const u = C.find((c) => c.k === 'unidad'); const enUnidad = (f: Trozo) => ((deducido || !u) && vistas.unidad ? vistas.unidad : u ? [u] : []).some((c) => f.x0 < c.x1 && f.x1 > c.x0 && ((!deducido && !!u) || f.x0 < centro(c)));
  const partida = (f: Trozo) => { const m = enUnidad(f) ? UNIDAD.exec(llano(f.t)) : null; return m && m[0].length < f.t.length ? cortar(f, m[0].length) : [f]; };
  for (const x of cuerpo) if (!x.e) for (const f of frases(x.ps, x.r.h).flatMap(partida)) {
    if (enUnidad(f) && (UNIDAD.exec(llano(f.t))?.[0].length === f.t.length || /^(METRICAS?|CUBICOS?|\(?(BIENES|SERVICIOS)\)?)$/.test(llano(f.t)))) { x.v.unidad.push(f.t); continue; }
    const bajo = (['codigo', 'unidad'] as const).find((k) => [...(vistas[k] ?? []), ...C.filter((c) => c.k === k && !deducido)].some((c) => (Math.min(f.x1, c.x1) - Math.max(f.x0, c.x0)) > (f.x1 - f.x0) * 0.5)); x.v[bajo ?? 'descripcion'].push(f.t);
  }
  // Una descripción en varios renglones queda centrada respecto de sus cifras: entre dos cifras, se corta donde hay más espacio.
  const dueno = cuerpo.map((x) => anclas.indexOf(x)); const pos = anclas.map((a) => cuerpo.indexOf(a));
  pos.forEach((p, a) => {
    if (a === 0) for (let k = 0; k < p; k++) dueno[k] = 0;
    const q = pos[a + 1] ?? cuerpo.length; let corte = q; let mayor = 0;
    if (q < cuerpo.length) for (let k = p + 1; k <= q; k++) { const g = cuerpo[k]!.y - cuerpo[k - 1]!.y; if (g > mayor + 0.5) { mayor = g; corte = k; } }
    for (let k = p + 1; k < q; k++) dueno[k] = k < corte ? a : a + 1;
  });
  const lineas = anclas.map(({ e }, i): LineaLeida => {
    const de = (k: keyof Textos) => cuerpo.filter((_, z) => dueno[z] === i).flatMap((x) => x.v[k]).join(' ').trim(); const unidad = de('unidad'); const descripcion = de('descripcion').replace(/^[^\p{L}\p{N}("«]+/u, '');
    return { codigo: de('codigo'), descripcion, unidad, cantidad: n(e!.cantidad), precio: n(e!.precio), descuento: n(e!.descuento) ?? 0, importe: n(e!.importe), clase: /SERVICIO/.test(llano(unidad)) || /^(FLETE|TRANSPORTE|SERVICIO)/.test(llano(descripcion)) ? 'servicio' : 'producto' };
  });
  return { lineas, desde: t ? desde : anclas.length ? cuerpo.indexOf(anclas[0]!) + desde : desde, hasta: j, cols: C, deducido };
}
