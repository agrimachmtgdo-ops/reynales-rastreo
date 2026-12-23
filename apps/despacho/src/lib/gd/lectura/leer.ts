/**
 * Lee una factura en el equipo de la persona: texto del PDF, código QR y, solo si no hay texto, OCR. El archivo no sale del navegador para
 * leerse y no interviene ningún servicio externo: los motores (pdf.js, jsQR y Tesseract) se sirven desde el propio panel.
 */
import jsQR from 'jsqr';
import { leerCuf, leerQrSin } from './cuf';
import { interpretar, type DatosLeidos, type Pagina } from './interpretar';

const BASE = '/lectura'; // copiados por scripts/copiar-lectura.mjs al compilar
const PAGINAS = 10; const PAGINAS_OCR = 3;
export interface UnaLectura { metodo: 'qr' | 'texto' | 'ocr'; motor: string; pagina: number; cuf: string; nit?: string; numero?: string }
export interface Leida { sha256: string; paginas: number; lecturas: UnaLectura[]; datos: DatosLeidos; conOcr: boolean; avisos: string[] }

function lienzo(w: number, h: number) { const c = document.createElement('canvas'); c.width = w; c.height = h; const x = c.getContext('2d', { willReadFrequently: true }); if (!x) throw new Error('Este navegador no permite leer la imagen.'); x.fillStyle = '#fff'; x.fillRect(0, 0, w, h); return { c, x }; }

/** jsQR falla con imágenes muy grandes o muy chicas: se prueba en varios tamaños. */
function buscarQr(origen: HTMLCanvasElement): string | null {
  for (const lado of [1600, 1100, 2400]) {
    const e = Math.min(1, lado / Math.max(origen.width, origen.height)); const w = Math.round(origen.width * e); const h = Math.round(origen.height * e); const { x } = lienzo(w, h); x.drawImage(origen, 0, 0, w, h);
    const qr = jsQR(x.getImageData(0, 0, w, h).data, w, h, { inversionAttempts: 'dontInvert' }); if (qr?.data) return qr.data;
    if (e === 1) break;
  }
  return null;
}

async function reconocer(imagenes: { n: number; c: HTMLCanvasElement }[], decir: (t: string) => void): Promise<Pagina[]> {
  const { createWorker, OEM } = await import('tesseract.js');
  const w = await createWorker('spa', OEM.LSTM_ONLY, { workerPath: `${BASE}/worker.min.js`, corePath: BASE, langPath: BASE, workerBlobURL: false, cacheMethod: 'none' });
  try {
    const r: Pagina[] = [];
    for (const { n, c } of imagenes) {
      decir(`Reconociendo las letras de la página ${n}…`);
      const { data } = await w.recognize(c, {}, { blocks: true, text: false });
      r.push({ n, ancho: c.width, palabras: (data.blocks ?? []).flatMap((b) => b.paragraphs.flatMap((p) => p.lines.flatMap((l) => l.words.filter((z) => z.confidence > 30).map((z) => ({ t: z.text, x: z.bbox.x0, y: l.bbox.y0, w: z.bbox.x1 - z.bbox.x0, h: l.bbox.y1 - l.bbox.y0 }))))) });
    }
    return r;
  } finally { await w.terminate(); }
}

export async function leerFactura(archivo: File, decir: (t: string) => void): Promise<Leida> {
  const bytes = new Uint8Array(await archivo.arrayBuffer()); const sha256 = [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map((b) => b.toString(16).padStart(2, '0')).join('');
  const imagenes: { n: number; c: HTMLCanvasElement }[] = []; let paginas: Pagina[] = []; let total = 1; const lecturas: UnaLectura[] = []; const avisos: string[] = []; let motorTexto = '';
  if (bytes[0] === 0x25 && bytes[1] === 0x50) {
    decir('Leyendo el texto del PDF…');
    const pdfjs = await import('pdfjs-dist'); pdfjs.GlobalWorkerOptions.workerSrc = `${BASE}/pdf.worker.min.mjs`; motorTexto = `pdf.js ${pdfjs.version}`;
    const tarea = pdfjs.getDocument({ data: bytes }); const doc = await tarea.promise; total = doc.numPages;
    if (total > PAGINAS) avisos.push(`El archivo tiene ${total} páginas: se leyeron las primeras ${PAGINAS}.`);
    for (let n = 1; n <= Math.min(total, PAGINAS); n++) {
      const p = await doc.getPage(n); const v = p.getViewport({ scale: 1 }); const t = await p.getTextContent();
      paginas.push({ n, ancho: v.width, palabras: t.items.flatMap((i) => ('str' in i && i.str.trim() ? [{ t: i.str, x: i.transform[4], y: v.height - i.transform[5] - i.height, w: i.width, h: i.height || 8 }] : [])) });
      const g = p.getViewport({ scale: Math.min(3, 2600 / Math.max(v.width, v.height)) }); const { c } = lienzo(Math.ceil(g.width), Math.ceil(g.height)); await p.render({ canvas: c, viewport: g }).promise; imagenes.push({ n, c });
    }
    await tarea.destroy();
  } else {
    const b = await createImageBitmap(archivo).catch(() => null); if (!b) throw new Error('Ese archivo no es un PDF ni una imagen que se pueda leer.');
    // El OCR acierta más con letras grandes: una imagen chica se amplía hasta el doble.
    const e = Math.min(2, 2600 / Math.max(b.width, b.height)); const { c, x } = lienzo(Math.round(b.width * e), Math.round(b.height * e)); x.drawImage(b, 0, 0, c.width, c.height); b.close(); imagenes.push({ n: 1, c });
  }
  decir('Buscando el código QR…');
  for (const { n, c } of imagenes) { const t = buscarQr(c); if (!t) continue; const q = leerQrSin(t); if (q) { if (!lecturas.some((l) => l.metodo === 'qr' && l.cuf === q.cuf)) lecturas.push({ metodo: 'qr', motor: 'jsQR 1.4.0', pagina: n, ...q }); } else if (!avisos.some((a) => a.includes('QR'))) avisos.push('Hay un código QR que no es del SIN: no se usó.'); }
  const letras = paginas.reduce((s, p) => s + p.palabras.reduce((z, x) => z + x.t.length, 0), 0); let conOcr = false; let datos = interpretar(paginas);
  if (letras < 80) { conOcr = true; paginas = await reconocer(imagenes.slice(0, PAGINAS_OCR), decir); datos = interpretar(paginas); motorTexto = 'Tesseract 7.0.0'; }
  if (datos.cuf) lecturas.push({ metodo: conOcr ? 'ocr' : 'texto', motor: motorTexto, pagina: datos.paginaCuf ?? 1, cuf: datos.cuf, nit: datos.emisor_nit, numero: datos.numero });
  // Lo que el CUF descifrado dice de sí mismo es más seguro que la letra leída, pero no la tapa: si difieren, la base lo observa.
  const i = leerCuf(lecturas.find((l) => leerCuf(l.cuf))?.cuf); if (i) { datos.emisor_nit ||= i.nit; datos.numero ||= i.numero; datos.fecha_emision ||= i.fecha; }
  return { sha256, paginas: total, lecturas, datos, conOcr, avisos };
}
