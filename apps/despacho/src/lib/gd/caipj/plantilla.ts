/**
 * CAIPJ-03. Abre un Excel que ya existe y escribe solo en las celdas que se le piden. Todo lo demás vuelve igual, byte por byte: formato, imágenes,
 * impresión, nombres de hojas y fórmulas. Una celda con fórmula no se toca nunca. Funciona en el navegador, sin enviar el archivo a ningún lado.
 */
const u16 = (d: DataView, p: number) => d.getUint16(p, true); const u32 = (d: DataView, p: number) => d.getUint32(p, true); const texto = new TextDecoder(); const bytes = new TextEncoder();
const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc32 = (b: Uint8Array) => { let c = 0xffffffff; for (const x of b) c = CRC[(c ^ x) & 255]! ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const pasar = async (b: Uint8Array, por: CompressionStream | DecompressionStream) => new Uint8Array(await new Response(new Blob([b as Uint8Array<ArrayBuffer>]).stream().pipeThrough(por)).arrayBuffer());
interface Entrada { nombre: string; central: Uint8Array; local: number; metodo: number; crc: number; comprimido: number; tamano: number }

function entradas(b: Uint8Array): Entrada[] {
  const d = new DataView(b.buffer, b.byteOffset, b.byteLength); let fin = b.length - 22; while (fin >= 0 && u32(d, fin) !== 0x06054b50) fin--; if (fin < 0) throw new Error('Ese archivo no es un Excel .xlsx.');
  const n = u16(d, fin + 10); let p = u32(d, fin + 16); if (n === 0xffff || p === 0xffffffff) throw new Error('Ese Excel es demasiado grande para una plantilla.'); const r: Entrada[] = [];
  for (let i = 0; i < n; i++) {
    if (u32(d, p) !== 0x02014b50) throw new Error('El archivo está dañado: vuelva a bajarlo.'); if (u16(d, p + 8) & 1) throw new Error('La plantilla tiene contraseña: guárdela sin contraseña.'); const largo = 46 + u16(d, p + 28) + u16(d, p + 30) + u16(d, p + 32);
    r.push({ nombre: texto.decode(b.subarray(p + 46, p + 46 + u16(d, p + 28))), central: b.slice(p, p + largo), local: u32(d, p + 42), metodo: u16(d, p + 10), crc: u32(d, p + 16), comprimido: u32(d, p + 20), tamano: u32(d, p + 24) }); p += largo;
  }
  return r;
}
const donde = (b: Uint8Array, e: Entrada) => { const d = new DataView(b.buffer, b.byteOffset, b.byteLength); return e.local + 30 + u16(d, e.local + 26) + u16(d, e.local + 28); };
async function leer(b: Uint8Array, e: Entrada): Promise<string> {
  if (e.metodo !== 0 && e.metodo !== 8) throw new Error('No se puede abrir ese Excel: guárdelo de nuevo como .xlsx.'); const x = b.subarray(donde(b, e), donde(b, e) + e.comprimido); const r = e.metodo ? await pasar(x, new DecompressionStream('deflate-raw')) : x; if (crc32(r) !== e.crc) throw new Error('El archivo está dañado: vuelva a bajarlo.'); return texto.decode(r);
}
/** Vuelve a armar el archivo: lo que no cambió se copia comprimido como estaba, en el mismo orden. */
async function armar(b: Uint8Array, es: Entrada[], nuevos: Map<string, string>): Promise<Uint8Array<ArrayBuffer>> {
  const partes: Uint8Array[] = []; const central: Uint8Array[] = []; let en = 0;
  for (const e of es) {
    const c = e.central.slice(); const dc = new DataView(c.buffer); const nombre = c.subarray(46, 46 + u16(dc, 28)); let datos = b.subarray(donde(b, e), donde(b, e) + e.comprimido); let crc = e.crc; let tamano = e.tamano; const t = nuevos.get(e.nombre);
    if (t !== undefined) { const x = bytes.encode(t); datos = await pasar(x, new CompressionStream('deflate-raw')); crc = crc32(x); tamano = x.length; dc.setUint16(10, 8, true); }
    const cab = new Uint8Array(30 + nombre.length); const h = new DataView(cab.buffer); h.setUint32(0, 0x04034b50, true); cab.set(c.subarray(6, 16), 4); h.setUint16(6, u16(dc, 8) & ~8, true); h.setUint32(14, crc, true); h.setUint32(18, datos.length, true); h.setUint32(22, tamano, true); h.setUint16(26, nombre.length, true); cab.set(nombre, 30);
    dc.setUint16(8, u16(dc, 8) & ~8, true); dc.setUint32(16, crc, true); dc.setUint32(20, datos.length, true); dc.setUint32(24, tamano, true); dc.setUint32(42, en, true); partes.push(cab, datos); central.push(c); en += cab.length + datos.length;
  }
  const largo = central.reduce((s, x) => s + x.length, 0); const fin = new Uint8Array(22); const f = new DataView(fin.buffer); f.setUint32(0, 0x06054b50, true); f.setUint16(8, es.length, true); f.setUint16(10, es.length, true); f.setUint32(12, largo, true); f.setUint32(16, en, true);
  const r = new Uint8Array(en + largo + 22); let p = 0; for (const x of [...partes, ...central, fin]) { r.set(x, p); p += x.length; } return r;
}

const sinXml = (t: string) => t.replace(/&(?:#x([0-9a-f]+)|#(\d+)|(amp|lt|gt|quot|apos));/gi, (_, h, n, e) => (h ? String.fromCodePoint(parseInt(h, 16)) : n ? String.fromCodePoint(+n) : ({ amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" } as Record<string, string>)[e]!));
const xml = (t: string) => t.replace(/[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/gu, '').replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c]!);
const textos = (x: string) => [...x.replace(/<rPh\b[\s\S]*?<\/rPh>/g, '').matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map((m) => sinXml(m[1]!)).join(''); const atributo = (x: string, n: string) => new RegExp(`\\s${n}="([^"]*)"`).exec(x)?.[1];
export const columna = (ref: string) => [...ref.replace(/\d/g, '')].reduce((s, c) => s * 26 + c.charCodeAt(0) - 64, 0); export const letra = (n: number): string => (n > 26 ? letra(Math.floor((n - 1) / 26)) : '') + String.fromCharCode(65 + ((n - 1) % 26));
export interface CeldaLeida { valor: string | number; formula: string | null }
const CELDA = /<c(?=[\s>/])([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g; const FILA = /<row(?=[\s>/])([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g;

export class HojaPlantilla {
  readonly nombre: string; readonly ruta: string; private x: string; private compartidos: string[]; readonly escritas = new Map<string, string | number>(); readonly celdas = new Map<string, CeldaLeida>(); readonly ocultas = new Set<number>(); readonly filas: number;
  constructor(nombre: string, ruta: string, x: string, compartidos: string[]) {
    if (!/<sheetData[\s>/]/.test(x)) throw new Error(`No se puede leer la hoja «${nombre}»: abra la plantilla en Excel y guárdela de nuevo.`); this.nombre = nombre; this.ruta = ruta; this.x = x; this.compartidos = compartidos; let ultima = 0;
    for (const f of x.matchAll(FILA)) { const n = Number(atributo(f[1]!, 'r')); ultima = Math.max(ultima, n || 0); if (atributo(f[1]!, 'hidden') === '1') this.ocultas.add(n); for (const c of (f[2] ?? '').matchAll(CELDA)) this.celdas.set(atributo(c[1]!, 'r') ?? '', this.leida(c[1]!, c[2] ?? '')); } this.filas = ultima;
  }
  private leida(a: string, x: string): CeldaLeida {
    const f = /<f(?=[\s>/])[^>]*?(?:\/>|>([\s\S]*?)<\/f>)/.exec(x); const v = /<v>([\s\S]*?)<\/v>/.exec(x)?.[1]; const t = atributo(a, 't'); const valor = t === 's' ? this.compartidos[Number(v)] ?? '' : t === 'inlineStr' ? textos(x) : v === undefined ? '' : t === 'str' || t === 'e' ? sinXml(v) : Number(v); return { valor, formula: f ? sinXml(f[1] ?? '') : null };
  }
  celda(ref: string): CeldaLeida { return this.celdas.get(ref) ?? { valor: '', formula: null }; }
  escribir(ref: string, v: string | number): void {
    if (this.celda(ref).formula !== null) throw new Error(`La celda ${ref} de «${this.nombre}» tiene una fórmula: no se escribe encima.`); if (typeof v === 'number' && !Number.isFinite(v)) throw new Error(`Falta el valor de la celda ${ref}.`); this.poner(ref, typeof v === 'number' ? '' : ' t="inlineStr"', typeof v === 'number' ? `<v>${v}</v>` : `<is><t xml:space="preserve">${xml(v)}</t></is>`); this.celdas.set(ref, { valor: v, formula: null }); this.escritas.set(ref, v);
  }
  private poner(ref: string, tipo: string, dentro: string): void {
    const n = ref.replace(/\D/g, ''); const k = columna(ref); let hecho = false;
    this.x = this.x.replace(FILA, (todo, a: string, cs: string | undefined) => {
      if (hecho || atributo(a, 'r') !== n) return todo; hecho = true; let puesto = false; let r = (cs ?? '').replace(CELDA, (c, ca: string) => { const suya = atributo(ca, 'r') ?? ''; if (puesto || columna(suya) < k) return c; puesto = true; const nueva = (at: string) => `<c${at}${tipo}>${dentro}</c>`; return suya === ref ? nueva(ca.replace(/\st="[^"]*"/, '').trimEnd()) : nueva(` r="${ref}"`) + c; }); if (!puesto) r += `<c r="${ref}"${tipo}>${dentro}</c>`; return `<row${a.trimEnd()}>${r}</row>`;
    }); if (!hecho) throw new Error(`«${this.nombre}» no tiene la fila ${n}.`);
  }
  /** Lo que muestran las fórmulas de esta hoja con los datos nuevos. Excel las vuelve a calcular al abrir; esto es para quien la mira sin habilitar la edición. */
  recalcular(): void {
    const memo = new Map<string, number | null>(); const de = (ref: string): number | null => { if (memo.has(ref)) return memo.get(ref)!; memo.set(ref, null); const c = this.celda(ref); const r = c.formula !== null ? calcular(c.formula, de, (x) => this.celda(x)) : typeof c.valor === 'number' ? c.valor : c.valor === '' ? 0 : null; memo.set(ref, r); return r; };
    this.x = this.x.replace(CELDA, (todo, a: string, dentro: string | undefined) => { if (!dentro || !/<f(?=[\s>/])/.test(dentro) || this.celda(atributo(a, 'r')!).formula?.includes('!')) return todo; const v = de(atributo(a, 'r')!); this.celdas.set(atributo(a, 'r')!, { ...this.celda(atributo(a, 'r')!), valor: v ?? '' }); return `<c${a.replace(/\st="[^"]*"/, '').trimEnd()}>${dentro.replace(/<v>[\s\S]*?<\/v>|<v\/>/, '')}${v === null ? '' : `<v>${v}</v>`}</c>`; });
  }
  get xml(): string { return this.x; }
}
/** Suma, resta, multiplicación, división, SUM y AVERAGE dentro de la hoja. Otra cosa: null, y la calcula Excel. */
function calcular(f: string, de: (ref: string) => number | null, leer: (ref: string) => CeldaLeida): number | null {
  const t = f.replace(/\s|\$/g, '').match(/[A-Z]+\(|[A-Z]{1,3}\d+(?::[A-Z]{1,3}\d+)?|\d+(?:\.\d+)?|[-+*/(),]/gi) ?? []; if (!t.length || t.join('') !== f.replace(/\s|\$/g, '')) return null; let i = 0; class No extends Error {} const val = (v: number | null) => { if (v === null || !Number.isFinite(v)) throw new No(); return v; };
  const rango = (r: string): string[] => { const [a, b = a] = r.toUpperCase().split(':') as [string, string?]; const s: string[] = []; for (let n = +a.replace(/\D/g, ''); n <= +b!.replace(/\D/g, ''); n++) for (let c = columna(a); c <= columna(b!); c++) s.push(letra(c) + n); return s; };
  const factor = (): number => { const x = t[i++]; if (x === undefined) throw new No(); if (x === '-') return -factor(); if (x === '+') return factor(); if (x === '(') { const v = suma(); if (t[i++] !== ')') throw new No(); return v; }
    if (/^(SUM|AVERAGE)\($/i.test(x)) { const vs: number[] = []; do { const r = t[i++]!; if (!/^[A-Z]{1,3}\d/i.test(r)) throw new No(); for (const c of rango(r)) { const y = leer(c); if (y.formula !== null || typeof y.valor === 'number') vs.push(val(de(c))); } } while (t[i] === ',' && ++i); if (t[i++] !== ')') throw new No(); const s = vs.reduce((a, b) => a + b, 0); return /^S/i.test(x) ? s : val(vs.length ? s / vs.length : null); }
    if (/^\d/.test(x)) return Number(x); if (/^[A-Z]{1,3}\d+$/i.test(x)) return val(de(x.toUpperCase())); throw new No(); };
  const producto = (): number => { let v = factor(); while (t[i] === '*' || t[i] === '/') v = t[i++] === '*' ? v * factor() : val(v / factor()); return v; }; const suma = (): number => { let v = producto(); while (t[i] === '+' || t[i] === '-') v = t[i++] === '+' ? v + producto() : v - producto(); return v; };
  try { const v = suma(); return i === t.length ? Math.round(v * 1e8) / 1e8 : null; } catch (e) { if (e instanceof No) return null; throw e; }
}

export interface Plantilla { hojas: HojaPlantilla[]; /** Días que hay que restar si el libro cuenta las fechas desde 1904. */ desfase: number; guardar: () => Promise<Uint8Array<ArrayBuffer>> }
export async function abrirPlantilla(b: Uint8Array): Promise<Plantilla> {
  const es = entradas(b); const e = (n: string) => es.find((x) => x.nombre === n); const w = e('xl/workbook.xml'); const rel = e('xl/_rels/workbook.xml.rels'); if (!w || !rel) throw new Error('Ese archivo no es un Excel .xlsx.'); const libro = await leer(b, w); const rutas = new Map([...(await leer(b, rel)).matchAll(/<Relationship\s[^>]*>/g)].map((m) => [atributo(m[0], 'Id'), atributo(m[0], 'Target')!]));
  const ss = e('xl/sharedStrings.xml'); const compartidos = ss ? [...(await leer(b, ss)).matchAll(/<si(?:\/>|>([\s\S]*?)<\/si>)/g)].map((m) => textos(m[1] ?? '')) : []; const hojas: HojaPlantilla[] = [];
  for (const m of libro.matchAll(/<sheet\s[^>]*>/g)) { const t = rutas.get(atributo(m[0], 'r:id')) ?? ''; const ruta = t.startsWith('/') ? t.slice(1) : `xl/${t}`; const x = e(ruta); if (x && /worksheets\//.test(ruta)) hojas.push(new HojaPlantilla(sinXml(atributo(m[0], 'name') ?? ''), ruta, await leer(b, x), compartidos)); } if (!hojas.length) throw new Error('No se pueden leer las hojas de la plantilla: ábrala en Excel y guárdela de nuevo como .xlsx.');
  return { hojas, desfase: /<workbookPr[^>]*\sdate1904="(1|true)"/.test(libro) ? 1462 : 0, guardar: async () => {
    const nuevos = new Map(hojas.filter((h) => h.escritas.size).map((h) => { h.recalcular(); return [h.ruta, h.xml] as const; })); if (!nuevos.size) throw new Error('No hay nada que escribir en esa plantilla.');
    // Lo único que cambia fuera de las hojas: que Excel recalcule todo al abrir.
    nuevos.set('xl/workbook.xml', /<calcPr\b/.test(libro) ? libro.replace(/<calcPr\b([^>]*?)(\/?)>/, (_, a: string, z: string) => `<calcPr${a.replace(/\sfullCalcOnLoad="[^"]*"/, '')} fullCalcOnLoad="1"${z}>`) : libro.replace(/(?=<(?:oleSize|customWorkbookViews|pivotCaches|smartTagPr|smartTagTypes|webPublishing|fileRecoveryPr|webPublishObjects|extLst)\b|<\/workbook>)/, '<calcPr fullCalcOnLoad="1"/>')); return armar(b, es, nuevos);
  } };
}
