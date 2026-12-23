/**
 * Lee una factura en el equipo de la persona: código QR, texto del PDF y OCR en las páginas que no tienen texto. El archivo no sale del
 * navegador para leerse y no interviene ningún servicio externo: los motores (pdf.js, jsQR y Tesseract) se sirven desde el propio panel.
 */
import jsQR from 'jsqr';
import { leerCuf, leerQrSin } from './cuf';
import { interpretar, type DatosLeidos, type Pagina } from './interpretar';
import { clasePagina, cobertura, PAGINAS, type PaginaLeida } from './paginas';

const BASE = '/lectura'; // copiados por scripts/copiar-lectura.mjs al compilar
/** De dónde salen los motores. El panel los sirve él mismo; la prueba local los lleva dentro de su propio archivo. */
export interface Motores { pdfTrabajador: string; pdf: Record<string, unknown>; ocr: Partial<import('tesseract.js').WorkerOptions> }
// wasmUrl: sin él, pdf.js no abre las imágenes de fax, JBIG2 y JPEG 2000 que usan muchos escáneres, y la hoja se vería en blanco.
const DEL_PANEL: Motores = { pdfTrabajador: `${BASE}/pdf.worker.min.mjs`, pdf: { wasmUrl: `${BASE}/` }, ocr: { workerPath: `${BASE}/worker.min.js`, corePath: BASE, langPath: BASE, workerBlobURL: false } };
export interface UnaLectura { metodo: 'qr' | 'texto' | 'ocr'; motor: string; pagina: number; cuf: string; nit?: string; numero?: string }
export interface Leida { sha256: string; paginas: PaginaLeida[]; lecturas: UnaLectura[]; datos: DatosLeidos; avisos: string[] }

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

const letrasDe = (p: Pagina) => p.palabras.reduce((s, x) => s + x.t.trim().length, 0);
/** Parte de los puntos que no son casi blancos. Alcanza con mirar uno de cada siete. */
function tintaDe(c: HTMLCanvasElement): { tinta: number; pura: boolean } {
  const d = c.getContext('2d', { willReadFrequently: true })!.getImageData(0, 0, c.width, c.height).data; let n = 0; let t = 0; let pura = true;
  for (let i = 0; i < d.length; i += 28) { t++; const s = d[i]! + d[i + 1]! + d[i + 2]!; if (s < 600) n++; if (s < 765) pura = false; }
  return { tinta: t ? n / t : 0, pura };
}
/** El OCR se enciende solo si alguna página lo necesita y se usa el mismo para todas. */
function lectorDeImagen(m: Motores) {
  let w: Promise<import('tesseract.js').Worker> | null = null;
  const abrir = async () => { const { createWorker, OEM } = await import('tesseract.js'); return createWorker('spa', OEM.LSTM_ONLY, { ...m.ocr, cacheMethod: 'none' }); };
  return {
    async leer(n: number, c: HTMLCanvasElement): Promise<Pagina> {
      const { data } = await (await (w ??= abrir())).recognize(c, {}, { blocks: true, text: false });
      return { n, ancho: c.width, palabras: (data.blocks ?? []).flatMap((b) => b.paragraphs.flatMap((p) => p.lines.flatMap((l) => l.words.filter((z) => z.confidence > 30).map((z) => ({ t: z.text, x: z.bbox.x0, y: l.bbox.y0, w: z.bbox.x1 - z.bbox.x0, h: l.bbox.y1 - l.bbox.y0 }))))) };
    },
    async cerrar() { await (await w?.catch(() => null))?.terminate(); },
  };
}

export async function leerFactura(archivo: File, decir: (t: string) => void, motores: Motores = DEL_PANEL): Promise<Leida> {
  const bytes = new Uint8Array(await archivo.arrayBuffer()); const sha256 = [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map((b) => b.toString(16).padStart(2, '0')).join('');
  const leidas: PaginaLeida[] = []; const textos: Pagina[] = []; const lecturas: UnaLectura[] = []; const avisos: string[] = []; const motor = new Map<number, string>(); const ocr = lectorDeImagen(motores);
  const qrDe = (n: number, c: HTMLCanvasElement) => {
    const t = buscarQr(c); if (!t) return; const q = leerQrSin(t);
    if (q) { if (!lecturas.some((l) => l.cuf === q.cuf)) lecturas.push({ metodo: 'qr', motor: 'jsQR 1.4.0', pagina: n, ...q }); } else if (!avisos.length) avisos.push('Hay un código QR que no es del SIN: no se usó.');
  };
  // La que no se puede reconocer queda como omitida, con lo poco que traiga: nunca pasa por leída.
  const reconocer = async (n: number, c: HTMLCanvasElement, propio: Pagina | null) => {
    const r = await ocr.leer(n, c).catch(() => null); const letras = r ? letrasDe(r) : 0; const mala = letras < 20;
    const usa = r && letras >= (propio ? letrasDe(propio) : 0) ? r : propio; if (usa) textos.push(usa);
    motor.set(n, 'Tesseract 7.0.0'); leidas.push({ n, clase: mala ? 'omitida' : 'escaneada', como: mala ? 'no se reconoció texto' : 'OCR', letras });
  };
  try {
    if (bytes[0] === 0x25 && bytes[1] === 0x50) {
      const pdfjs = await import('pdfjs-dist'); pdfjs.GlobalWorkerOptions.workerSrc = motores.pdfTrabajador;
      const tarea = pdfjs.getDocument({ ...motores.pdf, data: bytes }); const doc = await tarea.promise;
      // Una página a la vez: se dibuja, se busca el QR, se lee su texto o su imagen, y se suelta.
      for (let n = 1; n <= doc.numPages; n++) {
        if (n > PAGINAS) { leidas.push({ n, clase: 'omitida', como: `pasa de las ${PAGINAS} páginas que se leen`, letras: 0 }); continue; }
        decir(`Leyendo la página ${n} de ${doc.numPages}…`);
        try {
          const p = await doc.getPage(n); const v = p.getViewport({ scale: 1 }); const t = await p.getTextContent();
          const texto: Pagina = { n, ancho: v.width, palabras: t.items.flatMap((i) => ('str' in i && i.str.trim() ? [{ t: i.str, x: i.transform[4], y: v.height - i.transform[5] - i.height, w: i.width, h: i.height || 8 }] : [])) };
          const g = p.getViewport({ scale: Math.min(3, 2600 / Math.max(v.width, v.height)) }); const { c } = lienzo(Math.ceil(g.width), Math.ceil(g.height)); await p.render({ canvas: c, viewport: g }).promise; qrDe(n, c);
          const tapa = cobertura(await p.getOperatorList(), pdfjs.OPS, v.width * v.height); const letras = letrasDe(texto); const clase = clasePagina({ letras, cobertura: tapa, ...tintaDe(c) });
          if (clase === 'omitida') leidas.push({ n, clase, como: 'no se pudo ver su imagen', letras: 0 });
          else if (clase === 'escaneada') { decir(`Reconociendo las letras de la página ${n} de ${doc.numPages}…`); await reconocer(n, c, texto); }
          // Texto sobre una imagen de toda la hoja: es lo que reconoció el escáner, con sus errores. Vale como OCR.
          else { if (clase === 'texto') textos.push(texto); motor.set(n, tapa >= 0.5 ? 'texto del escáner' : `pdf.js ${pdfjs.version}`); leidas.push({ n, clase, como: clase === 'en_blanco' ? '' : tapa >= 0.5 ? 'texto del escáner' : 'texto del PDF', letras }); }
          c.width = 0; p.cleanup();
        } catch { leidas.push({ n, clase: 'omitida', como: 'no se pudo abrir', letras: 0 }); }
      }
      await tarea.destroy();
    } else {
      const b = await createImageBitmap(archivo).catch(() => null); if (!b) throw new Error('Ese archivo no es un PDF ni una imagen que se pueda leer.');
      // El OCR acierta más con letras grandes: una imagen chica se amplía hasta el doble.
      const e = Math.min(2, 2600 / Math.max(b.width, b.height)); const { c, x } = lienzo(Math.round(b.width * e), Math.round(b.height * e)); x.drawImage(b, 0, 0, c.width, c.height); b.close();
      decir('Buscando el código QR…'); qrDe(1, c); decir('Reconociendo las letras de la imagen…'); await reconocer(1, c, null);
    }
  } finally { await ocr.cerrar(); }
  const datos = interpretar(textos);
  for (const { n, cuf } of datos.cufs) { const m = motor.get(n) ?? ''; lecturas.push({ metodo: m.startsWith('pdf.js') ? 'texto' : 'ocr', motor: m, pagina: n, cuf, nit: datos.emisor_nit, numero: datos.numero }); }
  // Lo que el CUF descifrado dice de sí mismo es más seguro que la letra leída, pero no la tapa: si difieren, la base lo observa.
  const i = leerCuf(lecturas.find((l) => leerCuf(l.cuf))?.cuf); if (i) { datos.emisor_nit ||= i.nit; datos.numero ||= i.numero; datos.fecha_emision ||= i.fecha; }
  return { sha256, paginas: leidas, lecturas, datos, avisos };
}
