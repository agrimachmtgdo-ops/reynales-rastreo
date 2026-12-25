/**
 * Qué hacer con cada página. Un archivo puede mezclar páginas digitales y escaneadas: se decide una por una, y la que no se lee se dice.
 * Son cuentas puras: se prueban sin navegador.
 */
export type ClasePagina = 'texto' | 'escaneada' | 'en_blanco' | 'omitida';
export interface PaginaLeida { n: number; clase: ClasePagina; como: string; letras: number }
export const PAGINAS = 10; // se leen hasta diez por archivo; las demás se informan como omitidas

/** letras: las que trae el PDF; cobertura: parte de la página tapada por imágenes; tinta: parte de los puntos que no son blancos. */
export function clasePagina({ letras, cobertura, tinta, pura = false }: { letras: number; cobertura: number; tinta: number; pura?: boolean }): ClasePagina {
  // Una imagen grande que deja la página blanca pura, sin la mínima mancha del papel, es una imagen que no se pudo abrir: no se supone que está vacía.
  if (letras === 0 && pura && cobertura >= 0.3) return 'omitida';
  if (letras === 0 && tinta < 0.0005) return 'en_blanco';
  // Un sello o un encabezado digital sobre una hoja escaneada no es el texto de la hoja: con una imagen grande debajo se exige una página llena.
  if (letras >= (cobertura >= 0.5 ? 400 : 80)) return 'texto';
  if (letras > 0 && cobertura < 0.02 && tinta < 0.01) return 'texto'; // «Página 2 de 2» y nada más
  return 'escaneada';
}

type M = [number, number, number, number, number, number];
const por = (a: M, b: M): M => [a[0] * b[0] + a[2] * b[1], a[1] * b[0] + a[3] * b[1], a[0] * b[2] + a[2] * b[3], a[1] * b[2] + a[3] * b[3], a[0] * b[4] + a[2] * b[5] + a[4], a[1] * b[4] + a[3] * b[5] + a[5]];
/** Parte de la página que tapan las imágenes, según las instrucciones de dibujo del PDF (cada imagen ocupa el cuadrado unidad transformado). */
export function cobertura(ops: { fnArray: number[]; argsArray: unknown[] }, OPS: Record<string, number>, area: number): number {
  let m: M = [1, 0, 0, 1, 0, 0]; const pila: M[] = []; let suma = 0;
  const imagen = new Set([OPS.paintImageXObject, OPS.paintInlineImageXObject, OPS.paintImageMaskXObject]);
  ops.fnArray.forEach((f, i) => {
    const a = ops.argsArray[i] as unknown[] | null;
    if (f === OPS.save) pila.push(m); else if (f === OPS.restore) m = pila.pop() ?? m;
    else if (f === OPS.transform) m = por(m, a as unknown as M);
    else if (f === OPS.paintFormXObjectBegin) { pila.push(m); if (a?.[0]) m = por(m, Array.from(a[0] as ArrayLike<number>) as M); } else if (f === OPS.paintFormXObjectEnd) m = pila.pop() ?? m;
    else if (imagen.has(f)) suma += Math.abs(m[0] * m[3] - m[1] * m[2]);
  });
  return Math.min(1, suma / area);
}

const lista = (x: number[]) => new Intl.ListFormat('es', { type: 'conjunction' }).format(x.map(String));
export const sinLeer = (p: PaginaLeida[]) => p.filter((x) => x.clase === 'omitida').map((x) => x.n);
/** Lo que se dice en pantalla. Una lectura parcial nunca se presenta como completa. */
export function resumenPaginas(p: PaginaLeida[]): { parcial: boolean; texto: string } {
  const malas = sinLeer(p); const n = (c: ClasePagina) => p.filter((x) => x.clase === c).length; const t = p.length;
  if (malas.length) return { parcial: true, texto: `Lectura parcial: el archivo tiene ${t === 1 ? '1 página' : `${t} páginas`} y no se pudo leer ${malas.length === 1 ? 'la' : 'las'} ${lista(malas.slice(0, 20))}${malas.length > 20 ? ' y otras' : ''}. Los datos y el detalle pueden estar incompletos.` };
  const partes = [n('texto') && `${n('texto')} con texto`, n('escaneada') && `${n('escaneada')} reconocida${n('escaneada') === 1 ? '' : 's'} de la imagen`, n('en_blanco') && `${n('en_blanco')} en blanco`].filter(Boolean) as string[];
  return { parcial: false, texto: `${t === 1 ? 'Se leyó su única página' : `Se leyeron las ${t} páginas`}: ${new Intl.ListFormat('es', { type: 'conjunction' }).format(partes)}.` };
}
