import 'server-only';
import { deflateRawSync } from 'node:zlib';
import { pareceFormula } from './csv.ts';
import { escaparXml } from './textoXml.ts';

/**
 * Archivo Excel (.xlsx) mínimo, sin librerías: una o varias hojas con encabezado en negrita,
 * fila de encabezado fija, anchos de columna y números como números (para que Excel sume).
 * Un .xlsx es un ZIP con archivos XML (formato Office Open XML).
 */
export type Celda = string | number | boolean | null | undefined;
/** Fecha que Excel ordena y filtra como fecha, en DD/MM/AAAA (con hora: DD/MM/AAAA HH:MM, en hora de La Paz). */
export interface FechaExcel { serie: number; conHora: boolean }
export type CeldaExcel = Celda | FechaExcel;
const DIA_MS = 86_400_000;
/** Días entre 30/12/1899 (el cero de Excel) y 01/01/1970. */
const CERO_EXCEL = 25_569;
/** «2026-12-22» o un instante → su día. Un instante cuenta en el día de La Paz (UTC−4 todo el año). */
export function celdaFecha(iso: string | null | undefined): FechaExcel | null {
  if (!iso) return null;
  const ms = /^\d{4}-\d{2}-\d{2}$/.test(iso) ? Date.parse(`${iso}T00:00:00Z`) : Date.parse(iso) - 4 * 3_600_000;
  return Number.isFinite(ms) ? { serie: Math.floor(ms / DIA_MS) + CERO_EXCEL, conHora: false } : null;
}
/** Un instante → fecha y hora de La Paz, al minuto. */
export function celdaFechaHora(iso: string | null | undefined): FechaExcel | null {
  const ms = iso ? Date.parse(iso) - 4 * 3_600_000 : NaN;
  return Number.isFinite(ms) ? { serie: Math.floor(ms / 60_000) / 1440 + CERO_EXCEL, conHora: true } : null;
}
export interface Hoja<C = Celda> {
  /** Nombre de la pestaña (máximo 31 caracteres, sin : \ / ? * [ ]). */
  nombre: string;
  /** Líneas de título antes de la tabla (opcional). */
  titulo?: string[];
  encabezado: string[];
  filas: C[][];
  /** Ancho de cada columna en caracteres (opcional). */
  anchos?: number[];
  /** Columnas (desde 0) con formato Texto: Excel no cambia el orden de una fecha escrita ni quita los ceros de un número de cheque. */
  texto?: number[];
  /** Pone el filtro de Excel en el encabezado. */
  filtro?: boolean;
}

const escapar = escaparXml;

function columna(n: number): string {
  let s = '';
  for (let i = n + 1; i > 0; i = Math.floor((i - 1) / 26)) s = String.fromCharCode(65 + ((i - 1) % 26)) + s;
  return s;
}

function celdaXml(valor: CeldaExcel, ref: string, estilo: number): string {
  const s = estilo ? ` s="${estilo}"` : '';
  if (valor === null || valor === undefined || valor === '') return '';
  if (typeof valor === 'number') return Number.isFinite(valor) ? `<c r="${ref}"${s}><v>${valor}</v></c>` : '';
  if (typeof valor === 'boolean') return `<c r="${ref}" t="inlineStr"${s}><is><t>${valor ? 'Sí' : 'No'}</t></is></c>`;
  if (typeof valor === 'object') return `<c r="${ref}" s="${valor.conHora ? 5 : 4}"><v>${valor.serie}</v></c>`;
  // Un texto que empieza con = + - @ queda marcado como texto: Excel no lo convierte en fórmula ni al editar la celda.
  if (!estilo && pareceFormula(valor)) return `<c r="${ref}" t="inlineStr" s="6"><is><t xml:space="preserve">${escapar(valor)}</t></is></c>`;
  return `<c r="${ref}" t="inlineStr"${s}><is><t xml:space="preserve">${escapar(valor)}</t></is></c>`;
}

const largoCelda = (v: CeldaExcel) => (v && typeof v === 'object' ? (v.conHora ? 16 : 10) : String(v ?? '').length);

function hojaXml(h: Hoja<CeldaExcel>): string {
  const filas: string[] = [];
  let r = 1;
  for (const t of h.titulo ?? []) {
    filas.push(`<row r="${r}">${celdaXml(t, `A${r}`, r === 1 ? 2 : 0)}</row>`);
    r++;
  }
  if (h.titulo?.length) r++;
  const filaEncabezado = r;
  filas.push(`<row r="${r}">${h.encabezado.map((e, i) => celdaXml(e, `${columna(i)}${r}`, 1)).join('')}</row>`);
  r++;
  for (const f of h.filas) {
    filas.push(`<row r="${r}">${f.map((v, i) => celdaXml(v, `${columna(i)}${r}`, h.texto?.includes(i) ? 3 : 0)).join('')}</row>`);
    r++;
  }
  const anchos = h.encabezado.map((e, i) => {
    const largo = Math.max(e.length, ...h.filas.slice(0, 200).map((f) => largoCelda(f[i])));
    return h.anchos?.[i] ?? Math.min(50, Math.max(8, largo + 2));
  });
  const cols = `<cols>${anchos.map((w, i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"${h.texto?.includes(i) ? ' style="3"' : ''}/>`).join('')}</cols>`;
  const fijar = `<sheetViews><sheetView workbookViewId="0"><pane ySplit="${filaEncabezado}" topLeftCell="A${filaEncabezado + 1}" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>`;
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">${fijar}${cols}<sheetData>${filas.join('')}</sheetData>${h.filtro ? `<autoFilter ref="A${filaEncabezado}:${columna(h.encabezado.length - 1)}${filaEncabezado + h.filas.length}"/>` : ''}</worksheet>`;
}

const nombreHoja = (n: string, i: number) => (n.replace(/[:\\/?*[\]]/g, ' ').slice(0, 31).trim() || `Hoja ${i + 1}`);

/** Arma el libro completo y lo devuelve como bytes del .xlsx. */
export function libroXlsx(hojas: Hoja<CeldaExcel>[]): Buffer {
  const archivos: [string, string][] = [
    ['[Content_Types].xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${hojas.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join('')}</Types>`],
    ['_rels/.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['xl/workbook.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${hojas.map((h, i) => `<sheet name="${escapar(nombreHoja(h.nombre, i))}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('')}</sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${hojas.map((_, i) => `<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('')}<Relationship Id="rId${hojas.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`],
    // Estilos: 0 normal, 1 encabezado (negrita, fondo dorado claro), 2 título (negrita, 14 pt), 3 texto, 4 fecha, 5 fecha y hora, 6 texto que parece fórmula.
    ['xl/styles.xml', `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="2"><numFmt numFmtId="164" formatCode="dd/mm/yyyy"/><numFmt numFmtId="165" formatCode="dd/mm/yyyy\\ hh:mm"/></numFmts><fonts count="3"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="14"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFF6E7B0"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="7"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" quotePrefix="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`],
    ...hojas.map((h, i) => [`xl/worksheets/sheet${i + 1}.xml`, hojaXml(h)] as [string, string]),
  ];
  return zip(archivos.map(([nombre, texto]) => [nombre, Buffer.from(texto, 'utf8')]));
}

// ---- ZIP (método deflate) ----
const TABLA_CRC = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();
function crc32(b: Buffer): number {
  let c = 0xffffffff;
  for (let i = 0; i < b.length; i++) c = TABLA_CRC[(c ^ b[i]!) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function zip(archivos: [string, Buffer][]): Buffer {
  const partes: Buffer[] = [];
  const central: Buffer[] = [];
  let desplazamiento = 0;
  for (const [nombre, datos] of archivos) {
    const n = Buffer.from(nombre, 'utf8');
    const comprimido = deflateRawSync(datos);
    const crc = crc32(datos);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6); // nombres en UTF-8
    local.writeUInt16LE(8, 8); // deflate
    local.writeUInt16LE(0, 10);
    local.writeUInt16LE(0x21, 12); // 1980-01-01
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(comprimido.length, 18);
    local.writeUInt32LE(datos.length, 22);
    local.writeUInt16LE(n.length, 26);
    local.writeUInt16LE(0, 28);
    partes.push(local, n, comprimido);

    const c = Buffer.alloc(46);
    c.writeUInt32LE(0x02014b50, 0);
    c.writeUInt16LE(20, 4);
    c.writeUInt16LE(20, 6);
    c.writeUInt16LE(0x0800, 8);
    c.writeUInt16LE(8, 10);
    c.writeUInt16LE(0, 12);
    c.writeUInt16LE(0x21, 14);
    c.writeUInt32LE(crc, 16);
    c.writeUInt32LE(comprimido.length, 20);
    c.writeUInt32LE(datos.length, 24);
    c.writeUInt16LE(n.length, 28);
    c.writeUInt32LE(desplazamiento, 42);
    central.push(c, n);
    desplazamiento += 30 + n.length + comprimido.length;
  }
  const centralBuf = Buffer.concat(central);
  const fin = Buffer.alloc(22);
  fin.writeUInt32LE(0x06054b50, 0);
  fin.writeUInt16LE(archivos.length, 8);
  fin.writeUInt16LE(archivos.length, 10);
  fin.writeUInt32LE(centralBuf.length, 12);
  fin.writeUInt32LE(desplazamiento, 16);
  return Buffer.concat([...partes, centralBuf, fin]);
}
