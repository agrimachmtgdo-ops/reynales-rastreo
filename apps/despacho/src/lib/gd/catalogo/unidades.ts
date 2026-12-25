/**
 * De cantidad y unidad a kilos. Una equivalencia nunca se supone: o la unidad es de peso, o la propia factura escribe el peso, o Gerencia autorizó
 * cuánto pesa esa unidad, para ese producto y en esa fecha. Si no hay nada de eso, la conversión queda pendiente. La base repite lo mismo (gd__renglon).
 */
import { llano } from '../lectura/texto.ts';

export type Unidad = 'peso' | 'quintal' | 'bolsa' | 'big_bag' | 'litro' | 'otra';
/** producto: su denominación; vacío para todos. kilos: por unidad; en un litro, su densidad. desde y hasta: AAAA-MM-DD; sin hasta, sigue vigente. */
export interface Equivalencia { unidad: Exclude<Unidad, 'peso' | 'otra'>; producto: string; kilos: number; desde: string; hasta: string; respaldo: string; autoriza: string }
export interface Conversion { kilos: number | null; factor: number | null; por: 'unidad' | 'documento' | 'autorizada' | ''; respaldo: string; motivo: string }
export const POR: Record<Conversion['por'], string> = { unidad: 'La unidad es de peso', documento: 'Peso escrito en la factura', autorizada: 'Equivalencia autorizada', '': 'Pendiente' };

const junto = (t: string) => llano(t).replace(/\s+/g, ' ').trim();
const FIJAS: [RegExp, number][] = [[/^(KGS?|KILOS?|KILOGRAMOS?)$/, 1], [/^(TM?|TN|TON|TONELADAS?|TONELADAS?METRICAS?)$/, 1000], [/^(GR?S?|GRAMOS?)$/, 0.001]];
/** Kilos de una unidad de peso; null si no lo es. */
export const kilosFijos = (u: string): number | null => { const x = llano(u).replace(/[^A-Z]/g, ''); return FIJAS.find(([re]) => re.test(x))?.[1] ?? null; };
export function unidadDe(t: string): Unidad {
  const u = junto(t); return kilosFijos(t) !== null ? 'peso' : /^(QUINTAL(ES)?|QQS?)\b/.test(u) && !/METRIC/.test(u) ? 'quintal' : /^BIG ?BAGS?\b/.test(u) ? 'big_bag' : /^(BOLSAS?|SACOS?)\b/.test(u) ? 'bolsa' : /^(LITROS?|LTS?|L)\b/.test(u) ? 'litro' : 'otra';
}
const KG = String.raw`(\d{1,4}(?:[.,]\d{1,3})?) ?(?:KGS?|KILOS?|KILOGRAMOS?)\b`; const num = (t: string) => Number(t.replace(',', '.'));
/** El peso que escribe la factura: en la unidad, «Bolsa de 46 kg», o en la descripción, «240 bolsas de 50 kg», si 240 es la cantidad facturada. */
export function pesoEscrito(l: { unidad: string; descripcion: string; cantidad: number | null }): number | null {
  const u = new RegExp(String.raw`^[A-Z ]+\D*?${KG}`).exec(junto(l.unidad)); if (u) return num(u[1]!) || null;
  const d = new RegExp(String.raw`\b(\d{1,6}) (?:BOLSAS?|SACOS?|BIG ?BAGS?) DE ${KG}`).exec(junto(l.descripcion)); return d && ['bolsa', 'big_bag'].includes(unidadDe(l.unidad)) && Number(d[1]) === l.cantidad ? num(d[2]!) || null : null;
}
export const vigenteEn = (x: { desde: string; hasta: string }, fecha: string): boolean => !!fecha && x.desde <= fecha && (!x.hasta || fecha <= x.hasta);
const seis = (n: number) => Math.round((n + Number.EPSILON) * 1e6) / 1e6;
/** producto: la denominación del renglón, para la equivalencia que es solo suya. */
export function convertir(l: { unidad: string; descripcion: string; cantidad: number | null }, producto: string, fecha: string, eqs: Equivalencia[]): Conversion {
  const no = (motivo: string): Conversion => ({ kilos: null, factor: null, por: '', respaldo: '', motivo }); const si = (factor: number, por: Conversion['por'], respaldo = ''): Conversion => (l.cantidad === null ? no('No se leyó la cantidad') : { kilos: seis(l.cantidad * factor), factor, por, respaldo, motivo: '' });
  const fija = kilosFijos(l.unidad); if (fija !== null) return si(fija, 'unidad'); const escrito = pesoEscrito(l); if (escrito) return si(escrito, 'documento');
  const u = unidadDe(l.unidad); const xs = eqs.filter((e) => e.unidad === u && e.kilos > 0 && !!e.respaldo.trim() && !!e.autoriza.trim() && vigenteEn(e, fecha)); const e = xs.find((x) => x.producto && x.producto === producto) ?? (u === 'litro' ? undefined : xs.find((x) => !x.producto)); if (e) return si(e.kilos, 'autorizada', `${e.respaldo}. Autorizó ${e.autoriza}`);
  return no(l.unidad.trim() ? `Falta autorizar cuántos kilos tiene «${l.unidad.trim()}»` : 'La factura no trae la unidad');
}
