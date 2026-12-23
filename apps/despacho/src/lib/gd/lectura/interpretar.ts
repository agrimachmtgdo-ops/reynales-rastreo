/**
 * De palabras con su posición a los datos de la factura. Sirve igual para el texto del PDF y para lo que entrega el OCR. No adivina: lo que
 * no encuentra queda vacío y lo completa la persona. Es una función pura: se prueba sin navegador ni red.
 */
import { leerCuf, limpiarCuf } from './cuf.ts';

export interface Palabra { t: string; x: number; y: number; w: number; h: number }
export interface Pagina { n: number; ancho: number; palabras: Palabra[] }
export interface LineaLeida { codigo: string; descripcion: string; unidad: string; cantidad: number | null; precio: number | null; descuento: number; importe: number | null; clase: 'producto' | 'servicio' }
export interface DatosLeidos {
  cuf: string; cufs: { n: number; cuf: string }[]; emisor_nit: string; numero: string; fecha_emision: string; comprador: string; comprador_nit: string; moneda: 'BOB' | 'USD' | ''; tipo_cambio: number | null; incoterm: string;
  mercaderia: number | null; flete_nacional: number | null; flete_internacional: number | null; otros_gastos: number | null; descuento: number | null; total: number | null; total_bob: number | null; lineas: LineaLeida[];
}
interface Celda { t: string; x0: number; x1: number }
interface Renglon { y: number; h: number; celdas: Celda[]; t: string }

const llano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase();

/** Junta las palabras en renglones, y dentro del renglón en celdas separadas por un espacio ancho. */
export function renglones(p: Pagina): Renglon[] {
  const ps = p.palabras.filter((x) => x.t.trim()).sort((a, b) => a.y - b.y || a.x - b.x); const filas: Palabra[][] = [];
  for (const x of ps) { const f = filas.at(-1); const c = x.y + x.h / 2; const r = f?.[0]; if (f && r && Math.abs(r.y + r.h / 2 - c) < Math.max(r.h, x.h) * 0.45) f.push(x); else filas.push([x]); }
  return filas.map((f) => {
    f.sort((a, b) => a.x - b.x); const h = Math.max(...f.map((x) => x.h)); const celdas: Celda[] = [];
    for (const x of f) { const c = celdas.at(-1); const hueco = c ? x.x - c.x1 : 0; if (c && hueco < h * 0.9) { c.t += (hueco > h * 0.12 && !/\s$/.test(c.t) ? ' ' : '') + x.t; c.x1 = x.x + x.w; } else celdas.push({ t: x.t, x0: x.x, x1: x.x + x.w }); }
    for (const c of celdas) c.t = c.t.replace(/\s+/g, ' ').trim();
    return { y: f[0]!.y, h, celdas, t: celdas.map((c) => c.t).join('  ') };
  });
}

const CIFRA = /^-?\d{1,3}(?:[.,\s]\d{3})*(?:[.,]\d+)?$|^-?\d+(?:[.,]\d+)?$/;
/** «1.234,56» o «1,234.56»: se decide mirando todas las cifras del documento, no una sola. */
export function separador(cifras: string[]): ',' | '.' {
  let coma = 0; let punto = 0;
  for (const c of cifras) { if (/\.\d{3},\d+$/.test(c)) coma += 5; else if (/,\d{3}\.\d+$/.test(c)) punto += 5; else if (/,\d{1,2}$/.test(c)) coma++; else if (/\.\d{1,2}$/.test(c)) punto++; }
  return punto > coma ? '.' : ',';
}
export function cifra(t: string | undefined, decimal: ',' | '.'): number | null {
  const x = (t ?? '').replace(/(Bs\.?|BOB|USD|US\$|\$us\.?|\$)/gi, '').trim();
  if (!CIFRA.test(x)) return null;
  const n = Number(decimal === ',' ? x.replace(/[.\s]/g, '').replace(',', '.') : x.replace(/[,\s]/g, ''));
  return Number.isFinite(n) ? n : null;
}

const COLUMNAS: [keyof typeof VACIA, RegExp][] = [['codigo', /^(COD|NANDINA)/], ['cantidad', /^CANT/], ['unidad', /^UNI(DAD)?\b/], ['descripcion', /^(DESCRIP|DETALLE|CONCEPTO)/], ['precio', /^(PRECIO|P\.? ?UNIT)/], ['descuento', /^(DESCUENTO|DESC\.)/], ['importe', /^(SUB ?TOTAL|IMPORTE|TOTAL)/]];
const VACIA = { codigo: '', cantidad: '', unidad: '', descripcion: '', precio: '', descuento: '', importe: '' };
const FIN = /^(SUB ?TOTAL|TOTAL|SON\b|MONTO|IMPORTE|DESCUENTO|COSTOS|GASTOS|DESGLOSE)/;

/** Detalle: las columnas salen de los títulos de la tabla; cada renglón se ancla donde están la cantidad y el importe. */
function detalle(rs: Renglon[], decimal: ',' | '.'): { lineas: LineaLeida[]; desde: number; hasta: number } | null {
  const i = rs.findIndex((r) => { const k = r.celdas.map((c) => llano(c.t)); return k.some((x) => /^CANT/.test(x)) && k.some((x) => /^(DESCRIP|DETALLE|CONCEPTO)/.test(x)); });
  if (i < 0) return null;
  // Los títulos pueden ocupar dos o tres renglones: «PRECIO / UNITARIO».
  const titulos = [rs[i]!, ...[rs[i - 1], rs[i + 1], rs[i - 2]].filter((r): r is Renglon => !!r && Math.abs(r.y - rs[i]!.y) < rs[i]!.h * 2.6 && !r.celdas.some((c) => cifra(c.t, decimal) !== null))];
  const cols: { k: keyof typeof VACIA; x0: number; x1: number }[] = [];
  for (const r of titulos) for (const c of r.celdas) { const k = COLUMNAS.find(([, re]) => re.test(llano(c.t)))?.[0]; if (k && !cols.some((z) => z.k === k)) cols.push({ k, x0: c.x0, x1: c.x1 }); }
  if (!cols.some((c) => c.k === 'importe') || !cols.some((c) => c.k === 'precio')) return null;
  cols.sort((a, b) => a.x0 - b.x0);
  const columna = (c: Celda) => { const m = (c.x0 + c.x1) / 2; let mejor = cols[0]!; let d = Infinity; for (const z of cols) { const e = m < z.x0 ? z.x0 - m : m > z.x1 ? m - z.x1 : 0; if (e < d) { d = e; mejor = z; } } return mejor.k; };
  const cuerpo: { y: number; v: typeof VACIA }[] = []; let j = Math.max(...titulos.map((r) => rs.indexOf(r))) + 1; const desde = j;
  for (; j < rs.length; j++) { const r = rs[j]!; if (FIN.test(llano(r.celdas[0]!.t)) || (r.celdas.length <= 3 && r.celdas.some((c) => /^(SUB ?TOTAL|TOTAL)\b/.test(llano(c.t))))) break; const v = { ...VACIA }; for (const c of r.celdas) { const k = columna(c); v[k] = v[k] ? `${v[k]} ${c.t}` : c.t; } cuerpo.push({ y: r.y, v }); }
  const anclas = cuerpo.filter((x) => cifra(x.v.cantidad, decimal) !== null && cifra(x.v.importe, decimal) !== null);
  // Una descripción en varios renglones queda centrada respecto de sus cifras: entre dos cifras, se corta donde hay más espacio.
  const dueno = cuerpo.map((x) => anclas.indexOf(x)); const pos = anclas.map((a) => cuerpo.indexOf(a));
  pos.forEach((p, a) => {
    if (a === 0) for (let k = 0; k < p; k++) dueno[k] = 0;
    const q = pos[a + 1] ?? cuerpo.length; let corte = q; let mayor = 0;
    if (q < cuerpo.length) for (let k = p + 1; k <= q; k++) { const g = cuerpo[k]!.y - cuerpo[k - 1]!.y; if (g > mayor + 0.5) { mayor = g; corte = k; } }
    for (let k = p + 1; k < q; k++) dueno[k] = k < corte ? a : a + 1;
  });
  anclas.forEach((a, n) => { const suyos = cuerpo.filter((_, k) => dueno[k] === n); for (const k of ['codigo', 'unidad', 'descripcion'] as const) a.v = { ...a.v, [k]: suyos.map((x) => x.v[k]).filter(Boolean).join(' ') }; });
  return { desde, hasta: j, lineas: anclas.map(({ v }) => ({ codigo: v.codigo, descripcion: v.descripcion.replace(/^[^\p{L}\p{N}("«]+/u, ''), unidad: v.unidad, cantidad: cifra(v.cantidad, decimal), precio: cifra(v.precio, decimal), descuento: cifra(v.descuento, decimal) ?? 0, importe: cifra(v.importe, decimal), clase: /SERVICIO/.test(llano(v.unidad)) || /^(FLETE|TRANSPORTE|SERVICIO)/.test(llano(v.descripcion)) ? 'servicio' : 'producto' })) };
}

/** Busca el CUF junto a su rótulo. Suele venir partido en varias líneas: se unen hasta que se descifra. */
function buscarCuf(rs: Renglon[]): string {
  for (let i = 0; i < rs.length; i++) {
    const c = rs[i]!.celdas.find((x) => /AUTORIZACI|\bCUF\b/.test(llano(x.t))); if (!c) continue;
    const trozos: string[] = []; const mismo = llano(c.t).replace(/^.*?(AUTORIZACION|\bCUF\b)\s*[:.]?\s*/, '');
    if (/^[0-9A-F ]{4,}$/.test(mismo)) trozos.push(limpiarCuf(mismo));
    for (const x of rs[i]!.celdas) if (x.x0 > c.x0 && x !== c && /^[0-9A-F ]{4,}$/.test(llano(x.t))) trozos.push(limpiarCuf(x.t));
    for (let k = i; k <= Math.min(i + 6, rs.length - 1); k++) {
      if (k > i) { const x = rs[k]!.celdas.filter((z) => /^[0-9A-F ]{3,}$/.test(llano(z.t)) && z.x1 > c.x0 - 20).map((z) => limpiarCuf(z.t)); if (x.length) trozos.push(...x); else if (trozos.length) break; }
      const junto = trozos.join(''); if (junto.length >= 50 && leerCuf(junto)?.completo) return junto;
    }
    const junto = trozos.join(''); if (junto.length >= 30) return junto.slice(0, 80);
  }
  return '';
}

export function interpretar(paginas: Pagina[]): DatosLeidos {
  const d: DatosLeidos = { cuf: '', cufs: [], emisor_nit: '', numero: '', fecha_emision: '', comprador: '', comprador_nit: '', moneda: '', tipo_cambio: null, incoterm: '', mercaderia: null, flete_nacional: null, flete_internacional: null, otros_gastos: null, descuento: null, total: null, total_bob: null, lineas: [] };
  const todo = paginas.map((p) => ({ n: p.n, rs: renglones(p) })); const decimal = separador(todo.flatMap((p) => p.rs.flatMap((r) => r.celdas.map((c) => c.t.replace(/[^\d.,]/g, '')))));
  const exporta = todo.some((p) => p.rs.some((r) => /COMERCIAL DE EXPORTACION/.test(llano(r.t))));
  for (const { n, rs } of todo) {
    const k = buscarCuf(rs); if (k && !d.cufs.some((x) => x.cuf === k)) d.cufs.push({ n, cuf: k }); // el de cada página: un archivo puede traer más de una factura
    const t = detalle(rs, decimal); if (t) d.lineas.push(...t.lineas);
    let zona: 'nacional' | 'internacional' | '' = '';
    rs.forEach((r, i) => {
      if (t && i >= t.desde && i < t.hasta) return;
      const l = llano(r.t); const uno = (re: RegExp) => re.exec(l)?.[1]?.trim() ?? '';
      if (!d.emisor_nit) d.emisor_nit = uno(/(?:^|\s)NIT\s*:?\s+(\d{5,13})\b/);
      if (!d.numero) d.numero = uno(/(?:FACTURA|\bNRO|\bNUMERO)[^\d]{0,14}?N?\s*[°º.O]*\s*:?\s+(\d{1,10})\b/);
      if (!d.fecha_emision) { const m = /FECHA[^\d]{0,25}(\d{1,2})[/-](\d{1,2})[/-](\d{4})/.exec(l); if (m) d.fecha_emision = `${m[3]}-${m[2]!.padStart(2, '0')}-${m[1]!.padStart(2, '0')}`; }
      r.celdas.forEach((c, k) => {
        const u = llano(c.t); const resto = (re: RegExp) => { const m = re.exec(u); if (!m) return null; const x = c.t.slice(m[0].length).trim(); return x || r.celdas[k + 1]?.t || ''; };
        if (!d.comprador) d.comprador = resto(/^(NOMBRE ?\/ ?RAZON SOCIAL|RAZON SOCIAL|SENOR(ES)?|NOMBRE|CLIENTE|COMPRADOR|IMPORTADOR)\s*:?\s*/) ?? '';
        if (!d.comprador_nit) d.comprador_nit = (resto(/^(NIT ?\/ ?CI ?\/ ?CEX|NIT ?\/ ?CI|NRO\.? ?DOCUMENTO|DOCUMENTO)\s*:?\s*/) ?? '').slice(0, 30);
      });
      if (!d.incoterm) d.incoterm = uno(/INCOTERM[^:]*:?\s+([A-Z]{3})\b/);
      if (/(COSTOS|GASTOS)[^\d]*INTERNACIONALES/.test(l)) zona = 'internacional'; else if (/(COSTOS|GASTOS)[^\d]*NACIONALES/.test(l)) zona = 'nacional';
      const v = cifra(r.celdas.at(-1)?.t, decimal) ?? cifra(/([\d.,]+)\s*$/.exec(r.t)?.[1], decimal); if (v === null) return;
      if (/TIPO DE CAMBIO/.test(l)) d.tipo_cambio ??= v;
      else if (/TOTAL GENERAL|^TOTAL\b|MONTO TOTAL/.test(l) && !/DETALLE|FOB|GASTOS|COSTOS/.test(l)) { if (/USD|DOLAR|\$US/.test(l)) { d.total = v; d.moneda = 'USD'; } else if (/\bBS\b|BOLIVIANO|\bBOB\b/.test(l)) d.total_bob = v; else d.total ??= v; zona = ''; }
      else if (/TOTAL DETALLE|SUB ?TOTAL DETALLE/.test(l)) d.mercaderia = v;
      else if (/TOTAL|SUBTOTAL/.test(l)) zona = /FOB|GASTOS|COSTOS/.test(l) ? '' : zona;
      else if (/^DESCUENTO/.test(l)) d.descuento = v || d.descuento;
      else if (zona && v) { if (/FLETE|TRANSPORTE/.test(l)) { const k = zona === 'nacional' ? 'flete_nacional' : 'flete_internacional'; d[k] = (d[k] ?? 0) + v; } else d.otros_gastos = (d.otros_gastos ?? 0) + v; }
    });
  }
  d.cuf = d.cufs[0]?.cuf ?? '';
  if (!d.moneda && d.total_bob !== null) { d.moneda = 'BOB'; d.total ??= d.total_bob; }
  if (d.moneda === 'BOB' && exporta) d.moneda = ''; // una exportación sin su total en dólares a la vista: lo dice la persona
  if (exporta && d.mercaderia === null && d.lineas.length && d.lineas.every((x) => x.importe !== null)) d.mercaderia = Math.round(d.lineas.reduce((s, x) => s + x.importe!, 0) * 100) / 100;
  return d;
}

const centavos = (a: number, b: number) => Math.round(Math.abs(a - b) * 100);
const quiza = (a: number, b: number) => (centavos(a, b) === 1 ? ' Un centavo puede ser redondeo.' : '');
/** Aviso inmediato en pantalla, desde un centavo; la base repite estas cuentas al guardar y es la que cuenta. */
export function noCuadra(d: Pick<DatosLeidos, 'total' | 'flete_nacional' | 'flete_internacional' | 'otros_gastos' | 'descuento' | 'lineas'>): string[] {
  const f = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 }); const r: string[] = []; let suma = 0;
  d.lineas.forEach((x, i) => { suma += x.importe ?? 0; if (x.cantidad === null || x.precio === null || x.importe === null) return; const debe = Math.round((x.cantidad * x.precio - x.descuento) * 100) / 100; if (centavos(debe, x.importe)) r.push(`Renglón ${i + 1}: cantidad por precio da ${f(debe)} y dice ${f(x.importe)}.${quiza(debe, x.importe)}`); });
  if (d.total !== null && d.lineas.length) { const e = suma + (d.flete_nacional ?? 0) + (d.flete_internacional ?? 0) + (d.otros_gastos ?? 0) - (d.descuento ?? 0); if (centavos(e, d.total)) r.push(`Los renglones, con gastos y descuento, suman ${f(e)} y el total dice ${f(d.total)}.${quiza(e, d.total)}`); }
  return r;
}
