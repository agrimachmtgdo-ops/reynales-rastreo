/**
 * Un Excel (.xlsx) armado en el propio navegador, sin librerías y sin conexión: es un ZIP sin comprimir con archivos XML. Los textos van como texto,
 * nunca como fórmula. (El de lib/xlsx.ts es del servidor.)
 */
export type Celda = string | number | null | undefined;
/** t: texto (CUF, números de factura: Excel no los cambia). n: cifra. e: entero. f: fecha aaaa-mm-dd. r: resultado, con color. a: texto largo. */
export interface Hoja { nombre: string; nota: string; columnas: [titulo: string, tipo: 't' | 'n' | 'e' | 'f' | 'r' | 'a', ancho: number][]; filas: Celda[][] }

const xml = (t: string) => t.slice(0, 32000).replace(/[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/gu, '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);
const letra = (n: number): string => (n >= 26 ? letra(Math.floor(n / 26) - 1) : '') + String.fromCharCode(65 + (n % 26));
const texto = (ref: string, s: number, t: string) => `<c r="${ref}" s="${s}" t="inlineStr"><is><t xml:space="preserve">${xml(t)}</t></is></c>`;
const ROJO = /^(No cumple|No coincide|Con diferencia|Con \d|Distint|Repetida|Duplicada|Apartada|Anulada|Mal)/; const AMBAR = /^(Falta|Redondeo|Por revisar|Posible|Pendiente|Sin |No se puede|No está|Conciliada con)/; const VERDE = /^(Cumple|Coincide|Conciliada|Equivalente|Sí|Bien|Vinculada|Revisada)/;
function celda(v: Celda, tipo: Hoja['columnas'][number][1], ref: string): string {
  if (v === null || v === undefined || v === '') return ''; if (typeof v === 'number') return Number.isFinite(v) ? `<c r="${ref}" s="${tipo === 'e' ? 10 : 3}"><v>${v}</v></c>` : '';
  if (tipo === 'f' && /^\d{4}-\d\d-\d\d$/.test(v)) return `<c r="${ref}" s="4"><v>${Math.round((Date.parse(`${v}T00:00:00Z`) - Date.UTC(1899, 11, 30)) / 864e5)}</v></c>`;
  return texto(ref, tipo === 'r' ? (ROJO.test(v) ? 6 : AMBAR.test(v) ? 7 : VERDE.test(v) ? 8 : 2) : tipo === 'a' ? 5 : 2, v);
}
function hoja(h: Hoja): string {
  const fin = letra(h.columnas.length - 1); const cuerpo = h.filas.map((f, i) => `<row r="${i + 4}">${f.map((v, k) => celda(v, h.columnas[k]![1], `${letra(k)}${i + 4}`)).join('')}</row>`).join('');
  return `<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="3" topLeftCell="A4" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols>${h.columnas.map(([, , w], i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"/>`).join('')}</cols><sheetData><row r="1">${texto('A1', 9, h.nombre)}</row><row r="2">${texto('A2', 0, h.nota)}</row><row r="3">${h.columnas.map(([t], i) => texto(`${letra(i)}3`, 1, t)).join('')}</row>${cuerpo}</sheetData><autoFilter ref="A3:${fin}${h.filas.length + 3}"/><pageSetup orientation="landscape" fitToHeight="0"/></worksheet>`;
}
const fuente = (x = '') => `<font>${x}<sz val="11"/><name val="Calibri"/></font>`; const fondo = (c: string) => `<fill><patternFill patternType="solid"><fgColor rgb="${c}"/></patternFill></fill>`; const xf = (num: number, letraN: number, relleno: number, extra = '') => `<xf numFmtId="${num}" fontId="${letraN}" fillId="${relleno}" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="top"${extra}/></xf>`;
const ESTILOS = `<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0.00###"/><numFmt numFmtId="165" formatCode="dd/mm/yyyy"/></numFmts><fonts count="2">${fuente()}${fuente('<b/>')}</fonts><fills count="6"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>${fondo('FFDCEFE4')}${fondo('FFF8D9D5')}${fondo('FFFFF1CF')}${fondo('FFEAF5EE')}</fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="11">${xf(0, 0, 0)}${xf(0, 1, 2, ' wrapText="1"')}${xf(49, 0, 0)}${xf(164, 0, 0)}${xf(165, 0, 0)}${xf(49, 0, 0, ' wrapText="1"')}${xf(49, 0, 3)}${xf(49, 0, 4)}${xf(49, 0, 5)}${xf(0, 1, 0)}${xf(1, 0, 0)}</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`;

const CRC = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
function zip(archivos: [string, string][]): Uint8Array<ArrayBuffer> {
  const u = new TextEncoder(); const partes: Uint8Array[] = []; const central: Uint8Array[] = []; let en = 0;
  const cab = (firma: number, campos: [number, 2 | 4][]) => { const b = new DataView(new ArrayBuffer(4 + campos.reduce((s, [, n]) => s + n, 0))); b.setUint32(0, firma, true); let p = 4; for (const [v, n] of campos) { if (n === 2) b.setUint16(p, v, true); else b.setUint32(p, v, true); p += n; } return new Uint8Array(b.buffer); };
  for (const [nombre, t] of archivos) {
    const n = u.encode(nombre); const d = u.encode(t); let c = 0xffffffff; for (const x of d) c = CRC[(c ^ x) & 255]! ^ (c >>> 8); c = (c ^ 0xffffffff) >>> 0;
    const comun: [number, 2 | 4][] = [[20, 2], [0x800, 2], [0, 2], [0, 2], [0x21, 2], [c, 4], [d.length, 4], [d.length, 4], [n.length, 2], [0, 2]]; const l = cab(0x04034b50, comun);
    partes.push(l, n, d); central.push(cab(0x02014b50, [[20, 2], ...comun, [0, 2], [0, 2], [0, 2], [0, 4], [en, 4]]), n); en += l.length + n.length + d.length;
  }
  const largo = central.reduce((s, x) => s + x.length, 0); const todo = [...partes, ...central, cab(0x06054b50, [[0, 2], [0, 2], [archivos.length, 2], [archivos.length, 2], [largo, 4], [en, 4], [0, 2]])];
  const r = new Uint8Array(todo.reduce((s, x) => s + x.length, 0)); let p = 0; for (const x of todo) { r.set(x, p); p += x.length; } return r;
}
export function libro(hojas: Hoja[]): Uint8Array<ArrayBuffer> {
  const X = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'; const R = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'; const P = 'http://schemas.openxmlformats.org/package/2006'; const M = 'application/vnd.openxmlformats-officedocument.spreadsheetml';
  const filtros = hojas.map((h, i) => `<definedName name="_xlnm._FilterDatabase" localSheetId="${i}" hidden="1">'${xml(h.nombre)}'!$A$3:$${letra(h.columnas.length - 1)}$${h.filas.length + 3}</definedName>`).join('');
  return zip([
    ['[Content_Types].xml', `${X}<Types xmlns="${P}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="${M}.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="${M}.styles+xml"/>${hojas.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="${M}.worksheet+xml"/>`).join('')}</Types>`],
    ['_rels/.rels', `${X}<Relationships xmlns="${P}/relationships"><Relationship Id="rId1" Type="${R}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['xl/workbook.xml', `${X}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="${R}"><sheets>${hojas.map((h, i) => `<sheet name="${xml(h.nombre)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('')}</sheets><definedNames>${filtros}</definedNames></workbook>`],
    ['xl/_rels/workbook.xml.rels', `${X}<Relationships xmlns="${P}/relationships">${hojas.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${R}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('')}<Relationship Id="rId${hojas.length + 1}" Type="${R}/styles" Target="styles.xml"/></Relationships>`],
    ['xl/styles.xml', X + ESTILOS], ...hojas.map((h, i): [string, string] => [`xl/worksheets/sheet${i + 1}.xml`, X + hoja(h)]),
  ]);
}
