/**
 * Lee una factura en el equipo de la persona: código QR, texto del PDF y OCR en las páginas que no tienen texto. El archivo no sale del
 * navegador para leerse y no interviene ningún servicio externo: los motores (pdf.js, jsQR y Tesseract) se sirven desde el propio panel.
 */
import jsQR from 'jsqr';
import { acordar, aumentos, LETRAS_CUF, unirCuf, zonaCuf } from './ampliada';
import { leerCuf, leerQrSin } from './cuf';
import { puntaje, zonaTabla } from './detalle';
import { interpretar, noCuadra, type DatosLeidos, type Pagina, type Palabra } from './interpretar';
import { enderezar } from './texto';
import { clasePagina, cobertura, PAGINAS, type PaginaLeida } from './paginas';

export const QR_AJENO = 'Hay un código QR que no es del SIN: no se usó.';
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
    /** bloque: el recorte de una tabla, que se lee como un solo bloque para que no se salte columnas. */
    async leer(n: number, c: HTMLCanvasElement, bloque = false): Promise<Pagina & { cruda: Pagina }> {
      const k = await (w ??= abrir()); const modo = (m: string) => k.setParameters({ tessedit_pageseg_mode: m as import('tesseract.js').PSM }); if (bloque) await modo('6');
      const { data } = await k.recognize(c, {}, { blocks: true, text: false }).finally(() => (bloque ? modo('3') : undefined));
      // La altura y la posición de cada palabra salen de la línea de base: en una hoja apenas torcida, el recuadro de un renglón largo es mucho más alto que sus letras.
      const cruda: Palabra[] = [];
      return { n, ancho: c.width, cruda: { n, ancho: c.width, palabras: cruda }, palabras: (data.blocks ?? []).flatMap((b) => b.paragraphs.flatMap((p) => p.lines.flatMap((l) => {
        const { x0, y0, x1, y1 } = l.baseline; const m = x1 > x0 && Math.abs(y1 - y0) < (x1 - x0) * 0.1 ? (y1 - y0) / (x1 - x0) : 0; const alto = l.bbox.y1 - l.bbox.y0; const h = Math.max(alto * 0.45, alto - Math.abs(m) * (l.bbox.x1 - l.bbox.x0)); const pie = l.bbox.y1 - (m > 0 ? m * (l.bbox.x1 - l.bbox.x0) : 0);
        const ws = l.words.filter((z) => z.confidence > 30); for (const z of ws) cruda.push({ t: z.text, x: z.bbox.x0, y: l.bbox.y0, w: z.bbox.x1 - z.bbox.x0, h: alto });
        return ws.map((z) => ({ t: z.text, x: z.bbox.x0, y: pie + m * ((z.bbox.x0 + z.bbox.x1) / 2 - l.bbox.x0) - h, w: z.bbox.x1 - z.bbox.x0, h }));
      }))) };
    },
    /** Los renglones de un recorte, admitiendo solo los caracteres de un CUF. Después vuelve a leer normalmente. */
    async codigo(c: HTMLCanvasElement): Promise<string[]> {
      const k = await (w ??= abrir()); const modo = (m: string, letras: string) => k.setParameters({ tessedit_pageseg_mode: m as import('tesseract.js').PSM, tessedit_char_whitelist: letras });
      await modo('6', LETRAS_CUF);
      try { const { data } = await k.recognize(c, {}, { blocks: true, text: false }); return (data.blocks ?? []).flatMap((b) => b.paragraphs.flatMap((p) => p.lines.map((l) => l.words.map((z) => z.text).join('')))); } finally { await modo('3', ''); }
    },
    async cerrar() { await (await w?.catch(() => null))?.terminate(); },
  };
}

export async function leerFactura(archivo: File, decir: (t: string) => void, motores: Motores = DEL_PANEL): Promise<Leida> {
  const bytes = new Uint8Array(await archivo.arrayBuffer()); const sha256 = [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map((b) => b.toString(16).padStart(2, '0')).join('');
  const leidas: PaginaLeida[] = []; const textos: Pagina[] = []; const lecturas: UnaLectura[] = []; const avisos: string[] = []; const motor = new Map<number, string>(); const ocr = lectorDeImagen(motores);
  const ampliadas = new Map<number, string[]>();
  /** Mira otra vez, ampliado, el lugar del CUF. No recibe el QR. Si falla, queda lo que ya se había leído. */
  const ampliar = async (p: Pagina, recorte: (z: { x: number; y: number; w: number; h: number }, aumento: number) => Promise<HTMLCanvasElement>) => {
    const z = zonaCuf(p); if (!z) return; const r: string[] = []; ampliadas.set(p.n, r);
    // Cada tamaño se lee tal cual y apenas suavizado, que junta las letras cortadas de una fotocopia.
    for (const a of aumentos(z.letra)) {
      const c = await recorte(z, a); const s = lienzo(c.width, c.height); s.x.filter = `blur(${(z.letra * a * 0.035).toFixed(2)}px)`; s.x.drawImage(c, 0, 0);
      for (const k of [c, s.c]) { r.push(unirCuf(await ocr.codigo(k))); k.width = 0; }
    }
  };
  const qrDe = (n: number, c: HTMLCanvasElement) => {
    const t = buscarQr(c); if (!t) return; const q = leerQrSin(t);
    if (q) { if (!lecturas.some((l) => l.cuf === q.cuf)) lecturas.push({ metodo: 'qr', motor: 'jsQR 1.4.0', pagina: n, ...q }); } else if (!avisos.includes(QR_AJENO)) avisos.push(QR_AJENO);
  };
  /** Si algún renglón de productos no salió entero, lee otra vez solo la tabla, ampliada. Se queda con la lectura más completa; no mezcla números de dos lecturas. */
  const releerTabla = async (p: Pagina, recorte: Parameters<typeof ampliar>[1]): Promise<Pagina> => {
    let mejor = enderezar(p); const nota = (x: Pagina) => { const d = interpretar([x]); return { p: puntaje(d.lineas, d.mercaderia ?? d.subtotal), bien: d.lineas.length > 0 && d.lineas.every((l) => l.cantidad !== null && l.precio !== null && l.unidad && l.descripcion) && !noCuadra(d).length, anula: d.documento === 'anulacion' }; };
    let n = nota(mejor); const z = zonaTabla(mejor); if (n.bien || n.anula || !z) return mejor; const m = p.palabras.length ? (p.palabras[0]!.y - mejor.palabras[0]!.y) / Math.max(1, p.palabras[0]!.x + p.palabras[0]!.w / 2) : 0; const corre = Math.abs(m) * p.ancho;
    const y = Math.max(0, z.y0 - (m < 0 ? corre : 0)); const alto = z.y1 - z.y0 + corre; const dentro = (x: Palabra) => { const c = x.y + x.h / 2 - m * (x.x + x.w / 2); return c > z.y0 && c < z.y1; };
    for (const a of [1.6, 1.25, 2.1]) {
      const c = await recorte({ x: 0, y, w: p.ancho, h: alto }, a); const r = await ocr.leer(p.n, c, true); c.width = 0; const suyas = r.palabras.map((x) => ({ t: x.t, x: x.x / a, y: x.y / a + y, w: x.w / a, h: x.h / a })).filter(dentro);
      const otra = enderezar({ ...p, palabras: [...p.palabras.filter((x) => !dentro(x)), ...suyas] }); const v = nota(otra); if (v.p > n.p) { mejor = otra; n = v; } if (n.bien) break;
    }
    return mejor;
  };
  // La que no se puede reconocer queda como omitida, con lo poco que traiga: nunca pasa por leída.
  const reconocer = async (n: number, c: HTMLCanvasElement, propio: Pagina | null, recorte: Parameters<typeof ampliar>[1]) => {
    const r = await ocr.leer(n, c).catch(() => null); const letras = r ? letrasDe(r) : 0; const mala = letras < 20;
    const usa = r && letras >= (propio ? letrasDe(propio) : 0) ? r : propio; if (usa) textos.push(r && !mala ? await releerTabla(usa, recorte).catch(() => enderezar(usa)) : enderezar(usa)); if (r && !mala) await ampliar(r.cruda, recorte).catch(() => undefined);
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
          const recorte: Parameters<typeof ampliar>[1] = async (z, a) => { const q = lienzo(Math.ceil(z.w * a), Math.ceil(z.h * a)); await p.render({ canvas: q.c, viewport: p.getViewport({ scale: g.scale * a, offsetX: -z.x * a, offsetY: -z.y * a }) }).promise; return q.c; };
          if (clase === 'omitida') leidas.push({ n, clase, como: 'no se pudo ver su imagen', letras: 0 });
          else if (clase === 'escaneada') { decir(`Reconociendo las letras de la página ${n} de ${doc.numPages}…`); await reconocer(n, c, texto, recorte); }
          // Texto sobre una imagen de toda la hoja: es lo que reconoció el escáner, con sus errores. Vale como OCR.
          else { if (clase === 'texto') textos.push(texto); motor.set(n, tapa >= 0.5 ? 'texto del escáner' : `pdf.js ${pdfjs.version}`); leidas.push({ n, clase, como: clase === 'en_blanco' ? '' : tapa >= 0.5 ? 'texto del escáner' : 'texto del PDF', letras });
            if (clase === 'texto' && tapa >= 0.5) await ampliar({ n, ancho: c.width, palabras: texto.palabras.map((x) => ({ t: x.t, x: x.x * g.scale, y: x.y * g.scale, w: x.w * g.scale, h: x.h * g.scale })) }, recorte).catch(() => undefined); }
          c.width = 0; p.cleanup();
        } catch { leidas.push({ n, clase: 'omitida', como: 'no se pudo abrir', letras: 0 }); }
      }
      await tarea.destroy();
    } else {
      const b = await createImageBitmap(archivo).catch(() => null); if (!b) throw new Error('Ese archivo no es un PDF ni una imagen que se pueda leer.');
      // El OCR acierta más con letras grandes: una imagen chica se amplía hasta el doble.
      const e = Math.min(2, 2600 / Math.max(b.width, b.height)); const { c, x } = lienzo(Math.round(b.width * e), Math.round(b.height * e)); x.drawImage(b, 0, 0, c.width, c.height); b.close();
      decir('Buscando el código QR…'); qrDe(1, c); decir('Reconociendo las letras de la imagen…'); await reconocer(1, c, null, async (z, a) => { const q = lienzo(Math.ceil(z.w * a), Math.ceil(z.h * a)); q.x.imageSmoothingQuality = 'high'; q.x.drawImage(c, z.x, z.y, z.w, z.h, 0, 0, q.c.width, q.c.height); return q.c; });
    }
  } finally { await ocr.cerrar(); }
  const datos = interpretar(textos);
  // La lectura de la hoja entera cuenta como una más: si dos completas se contradicen, no se elige y lo compara una persona.
  for (const [n, otras] of ampliadas) {
    const suyos = datos.cufs.filter((x) => x.n === n); if (suyos.length > 1) continue; const { cuf, contradice } = acordar([...suyos.map((x) => x.cuf), ...otras]);
    if (contradice) avisos.push(`El CUF impreso en la página ${n} se leyó de más de una manera: compárelo letra por letra.`);
    if (cuf || contradice) { datos.cufs = datos.cufs.filter((x) => x.n !== n); if (cuf && !datos.cufs.some((x) => x.cuf === cuf)) datos.cufs.push({ n, cuf }); motor.set(n, `${motor.get(n) ?? ''}, CUF ampliado`); }
  }
  datos.cuf = datos.cufs[0]?.cuf ?? '';
  for (const { n, cuf } of datos.cufs) { const m = motor.get(n) ?? ''; lecturas.push({ metodo: m.startsWith('pdf.js') ? 'texto' : 'ocr', motor: m, pagina: n, cuf, nit: datos.emisor_nit, numero: datos.numero }); }
  // Lo que el CUF descifrado dice de sí mismo es más seguro que la letra leída, pero no la tapa: si difieren, la base lo observa.
  const i = leerCuf(lecturas.find((l) => leerCuf(l.cuf))?.cuf); if (i) { datos.emisor_nit ||= i.nit; datos.numero ||= i.numero; datos.fecha_emision ||= i.fecha; }
  return { sha256, paginas: leidas, lecturas, datos, avisos };
}
