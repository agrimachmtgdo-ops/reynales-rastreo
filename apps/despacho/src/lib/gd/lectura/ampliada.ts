/**
 * Segunda lectura del CUF impreso en una hoja escaneada o fotografiada: se amplía el lugar donde está y se admiten solo sus 16 caracteres posibles.
 * No conoce lo que dijo el QR, ni directa ni indirectamente: si lo usara, dejaría de ser una segunda lectura. Aquí está lo que decide; dibujar y
 * reconocer es de leer.ts.
 */
import { leerCuf, limpiarCuf } from './cuf.ts';
import type { Pagina, Palabra } from './interpretar.ts';

export const LETRAS_CUF = '0123456789ABCDEF';
export interface Zona { x: number; y: number; w: number; h: number; letra: number }
const llano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase();
/** Un trozo de CUF leído con alguna letra equivocada: mezcla números y letras, y casi todas son posibles. Un NIT o un nombre no pasan. */
const parece = (t: string) => { const v = limpiarCuf(t); return v.length >= 8 && /\d/.test(v) && /[A-Z]/.test(v) && (v.match(/[0-9A-F]/g)?.length ?? 0) >= v.length * 0.7; };

/** Dónde está: junto a su rótulo o, si el rótulo no se leyó, donde haya renglones que parecen un CUF. */
export function zonaCuf(p: Pagina): Zona | null {
  const rotulo = p.palabras.find((x) => /AUTORIZACI|^CUF\b/.test(llano(x.t))); const cerca = (x: Palabra) => !rotulo || (x.y > rotulo.y - rotulo.h && x.y < rotulo.y + rotulo.h * 9 && x.x + x.w > rotulo.x);
  const trozos: Palabra[] = [];
  for (const x of p.palabras.filter((z) => parece(z.t) && cerca(z)).sort((a, b) => a.y - b.y)) { const u = trozos.at(-1); if (!u || x.y - u.y < u.h * 3.5) trozos.push(x); }
  const guia = trozos[0] ?? rotulo; if (!guia) return null;
  const letra = guia.h; const arriba = Math.min(guia.y, trozos.length && rotulo && rotulo.y > guia.y - letra * 3.5 ? rotulo.y : guia.y) - letra * 0.45;
  const x = trozos.length ? Math.min(...trozos.map((z) => z.x)) - letra * 0.6 : rotulo!.x + rotulo!.w + letra * 0.3; const fin = trozos.length ? Math.max(...trozos.map((z) => z.x + z.w)) + letra * 2 : p.ancho;
  const abajo = Math.max(arriba + letra * 8, ...trozos.map((z) => z.y + z.h * 2.5)); const w = Math.min(p.ancho, fin) - Math.max(0, x); if (w < letra * 4) return null;
  return { x: Math.max(0, x), y: Math.max(0, arriba), w, h: abajo - Math.max(0, arriba), letra };
}
/** Cuánto ampliar para que la letra quede del tamaño que el OCR lee mejor. Se prueban tres tamaños, porque cada uno se equivoca en letras distintas. */
export const aumentos = (letra: number): number[] => [46, 60, 34].map((alto) => Math.min(6, Math.max(1, alto / letra)));

/** Une los renglones hasta que el CUF se descifra completo. Lo que haya antes (hasta dos renglones) o después no es del CUF. */
export function unirCuf(renglones: string[]): string {
  const r = renglones.map(limpiarCuf).filter((x) => x.length > 2);
  for (let i = 0; i < Math.min(3, r.length); i++) { let j = ''; for (const x of r.slice(i, i + 7)) { j += x; if (leerCuf(j)?.completo) return j; } }
  return '';
}
/** Una sola respuesta completa: esa. Dos respuestas completas que se contradicen: ninguna, y lo compara una persona. Lo incompleto no opina. */
export function acordar(lecturas: string[]): { cuf: string; contradice: boolean } {
  const distintas = [...new Set(lecturas.filter((x) => leerCuf(x)?.completo))]; return { cuf: distintas.length === 1 ? distintas[0]! : '', contradice: distintas.length > 1 };
}
