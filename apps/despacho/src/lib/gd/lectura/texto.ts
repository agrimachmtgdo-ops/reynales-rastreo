/** De palabras sueltas con su posición a renglones y celdas, y de texto a cifras. Lo usan la lectura de los datos y la de los productos. */
export interface Palabra { t: string; x: number; y: number; w: number; h: number }
export interface Pagina { n: number; ancho: number; palabras: Palabra[] }
export interface LineaLeida { codigo: string; descripcion: string; unidad: string; cantidad: number | null; precio: number | null; descuento: number; importe: number | null; clase: 'producto' | 'servicio' }
export interface Celda { t: string; x0: number; x1: number }
export interface Renglon { y: number; h: number; celdas: Celda[]; t: string; palabras: Palabra[] }

/** Kilos por unidad, como en la base (gd__kg_unidad): solo las que no admiten duda. Un quintal o una bolsa pueden pesar distinto. */
export const kilosDe = (unidad: string): string => { const u = unidad.trim().normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase(); return /^(KILOGRAMOS?|KILOS?|KGS?\.?)$/.test(u) ? '1' : /^(TONELADAS?( METRICAS?)?|TM|TN|T)\.?$/.test(u) ? '1000' : /^(GRAMOS?|GRS?|G)\.?$/.test(u) ? '0.001' : ''; };
export const llano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase();

/**
 * Una hoja escaneada o fotografiada casi nunca está derecha: a lo ancho de la página, medio grado ya corre un renglón sobre el siguiente. Se busca la
 * inclinación, de hasta dos grados y medio, con la que más palabras quedan en los mismos renglones, y se descuenta.
 */
export function enderezar(p: Pagina): Pagina {
  if (p.palabras.length < 12) return p; const alto = p.palabras.map((x) => x.h).sort((a, b) => a - b)[Math.floor(p.palabras.length / 2)]!; const paso = Math.max(1, alto / 5); let mejor = 0; let puntaje = -1;
  for (let k = 0; k <= 90; k++) { const m = (k % 2 ? -1 : 1) * Math.ceil(k / 2) * 0.001; const c = new Map<number, number>(); for (const x of p.palabras) { const y = (x.y + x.h / 2 - m * (x.x + x.w / 2)) / paso; for (const z of [Math.floor(y), Math.floor(y) + 1]) c.set(z, (c.get(z) ?? 0) + Math.min(6, x.t.length)); } let s = 0; for (const v of c.values()) s += v * v; if (s > puntaje * 1.002) { puntaje = s; mejor = m; } }
  return mejor ? { ...p, palabras: p.palabras.map((x) => ({ ...x, y: x.y - mejor * (x.x + x.w / 2) })) } : p;
}

/** Junta las palabras en renglones, y dentro del renglón en celdas separadas por un espacio ancho. */
export function renglones(p: Pagina): Renglon[] {
  // Un sello o un logotipo de letras enormes no es un renglón: taparía a los que cruza.
  const media = p.palabras.map((x) => x.h).sort((a, b) => a - b)[Math.floor(p.palabras.length / 2)] ?? 0;
  const ps = p.palabras.filter((x) => x.t.trim() && x.h <= media * 3.2).sort((a, b) => a.y - b.y || a.x - b.x); const filas: Palabra[][] = [];
  for (const x of ps) { const f = filas.at(-1); const c = x.y + x.h / 2; const r = f?.[0]; if (f && r && Math.abs(r.y + r.h / 2 - c) < Math.max(r.h, x.h) * 0.45) f.push(x); else filas.push([x]); }
  return filas.map((f) => {
    f.sort((a, b) => a.x - b.x); const h = Math.max(...f.map((x) => x.h)); const celdas: Celda[] = [];
    for (const x of f) { const c = celdas.at(-1); const hueco = c ? x.x - c.x1 : 0; if (c && hueco < h * 0.9) { c.t += (hueco > h * 0.17 && !/\s$/.test(c.t) ? ' ' : '') + x.t; c.x1 = x.x + x.w; } else celdas.push({ t: x.t, x0: x.x, x1: x.x + x.w }); }
    for (const c of celdas) c.t = c.t.replace(/\s+/g, ' ').trim();
    return { y: f[0]!.y, h, celdas, t: celdas.map((c) => c.t).join('  '), palabras: f };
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
  // Un número con los dos separadores dice cuál es el decimal, aunque el resto del documento use el otro.
  if (/^-?\d{1,3}(\.\d{3})+,\d+$/.test(x)) decimal = ','; else if (/^-?\d{1,3}(,\d{3})+\.\d+$/.test(x)) decimal = '.';
  // «20.46» no puede ser 2046 aunque el documento use coma: después de un separador de miles van tres cifras.
  const m = /^-?\d+([.,])(\d+)$/.exec(x); if (m && m[2]!.length !== 3) return Number(x.replace(',', '.'));
  const n = Number(decimal === ',' ? x.replace(/[.\s]/g, '').replace(',', '.') : x.replace(/[,\s]/g, ''));
  return Number.isFinite(n) ? n : null;
}
export const decimalesDe = (t: string): number => /[.,](\d+)$/.exec(t.replace(/[.,]+$/, ''))?.[1]?.length ?? 0;
