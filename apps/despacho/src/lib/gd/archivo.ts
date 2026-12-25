/**
 * Gestión documental · GD-01 · Reglas de los archivos del depósito privado «gd» (sin red ni base: se prueba solo).
 *
 * El navegador sube el archivo a una ruta opaca; el servidor lo vuelve a leer del depósito, comprueba qué es de verdad por
 * sus primeros bytes y calcula la huella SHA-256 sobre lo guardado. Lo que diga el navegador (nombre, tipo, huella) no cuenta.
 */
import { createHash, randomUUID } from 'node:crypto';

export const DEPOSITO_GD = 'gd';
export const BYTES_MAXIMOS = 20 * 1024 * 1024;
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/** Tipos admitidos y su extensión. Igual que allowed_mime_types del depósito (20280602000100_gd_deposito.sql). */
export const EXTENSION: Record<string, string> = {
  'application/pdf': 'pdf', 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/xml': 'xml', [XLSX]: 'xlsx',
};

const empieza = (b: Uint8Array, firma: number[], desde = 0) => firma.every((v, i) => b[desde + i] === v);
const ascii = (b: Uint8Array, desde: number, hasta: number) => Buffer.from(b.subarray(desde, hasta)).toString('latin1');

/** Tipo real según el contenido; null si no es uno de los admitidos. */
export function tipoReal(bytes: Uint8Array): string | null {
  if (ascii(bytes, 0, 5) === '%PDF-') return 'application/pdf';
  if (empieza(bytes, [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (empieza(bytes, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return 'image/png';
  if (ascii(bytes, 0, 4) === 'RIFF' && ascii(bytes, 8, 12) === 'WEBP') return 'image/webp';
  // Un .xlsx es un ZIP con su hoja de contenidos; un ZIP cualquiera (o un libro con macros) no se admite.
  if (empieza(bytes, [0x50, 0x4b, 0x03, 0x04])) {
    const texto = Buffer.from(bytes).toString('latin1');
    return texto.includes('[Content_Types].xml') && texto.includes('xl/workbook.xml') && !texto.includes('vbaProject.bin') ? XLSX : null;
  }
  const inicio = Buffer.from(bytes.subarray(0, 512)).toString('utf8').replace(/^\uFEFF/, '').trimStart();
  if (inicio.startsWith('<?xml') && !/<(html|svg)[\s>]/i.test(inicio)) return 'application/xml';
  return null;
}

/** Un XML con DOCTYPE o entidades propias puede traer contenido de fuera: no se lee. */
export const xmlSeguro = (bytes: Uint8Array): boolean => !/<!(DOCTYPE|ENTITY)/i.test(Buffer.from(bytes).toString('utf8'));

export const huella = (bytes: Uint8Array): string => createHash('sha256').update(bytes).digest('hex');

/** <id del documento>/<id al azar>.<extensión>: sin nombres de clientes, números ni fechas. */
export function rutaNueva(documento: string, mime: string): string {
  const ext = EXTENSION[mime];
  if (!ext) throw new Error('Ese tipo de archivo no se admite.');
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(documento)) throw new Error('Documento no válido.');
  return `${documento}/${randomUUID()}.${ext}`;
}

export type Revision = { ok: true; mime: string; sha256: string; bytes: number } | { ok: false; mensaje: string };

/** Revisión completa del archivo ya guardado, antes de registrarlo como versión con gd_version_registrar. */
export function revisarArchivo(bytes: Uint8Array, mimeDeclarado: string): Revision {
  if (bytes.length === 0) return { ok: false, mensaje: 'El archivo está vacío.' };
  if (bytes.length > BYTES_MAXIMOS) return { ok: false, mensaje: 'El archivo pesa más de 20 MB.' };
  const mime = tipoReal(bytes);
  if (!mime) return { ok: false, mensaje: 'Solo se admiten PDF, fotos (JPG, PNG, WebP), XML y Excel (.xlsx).' };
  if (mime !== (mimeDeclarado === 'text/xml' ? 'application/xml' : mimeDeclarado)) return { ok: false, mensaje: 'El contenido del archivo no corresponde a su tipo.' };
  if (mime === 'application/xml' && !xmlSeguro(bytes)) return { ok: false, mensaje: 'El XML trae referencias externas y no se puede guardar.' };
  return { ok: true, mime: mimeDeclarado, sha256: huella(bytes), bytes: bytes.length };
}
