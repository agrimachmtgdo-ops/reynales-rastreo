/**
 * Lo que Gerencia autoriza para leer las facturas en un equipo sin conexión: equivalencias, clases, rangos y correcciones. Se guarda en un archivo que
 * queda en el equipo. En el ERP lo mismo está en gd_parametros y gd_correcciones, con la autorización de cada usuario; aquí el nombre es declarado.
 */
import { CLASE, denominacion, type Clasificado } from './productos.ts';
import type { Correccion } from './correcciones.ts';
import { vigenteEn, type Equivalencia } from './unidades.ts';

/** Lo habitual de un producto: precio por tonelada en su moneda, y toneladas por renglón. null: sin límite. */
export interface Rango { que: 'precio' | 'cantidad'; producto: string; mercado: string; moneda: string; minimo: number | null; maximo: number | null; desde: string; hasta: string; respaldo: string; autoriza: string }
export interface Catalogo { equivalencias: Equivalencia[]; clases: Clasificado[]; rangos: Rango[]; correcciones: Correccion[] }
export const VACIO: Catalogo = { equivalencias: [], clases: [], rangos: [], correcciones: [] };

export interface Alerta { regla: 'clase' | 'conversion' | 'unidad' | 'precio' | 'cantidad' | 'fuentes'; texto: string }
export const ALERTA: Record<Alerta['regla'], string> = { clase: 'Clase por confirmar', conversion: 'Conversión sin respaldo', unidad: 'Unidad incompatible', precio: 'Precio fuera de lo habitual', cantidad: 'Cantidad fuera de lo habitual', fuentes: 'No coincide con otra fuente' };
const cifra = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 3 });
/** El rango que rige ese día. Sin uno autorizado no hay alerta: el programa no inventa qué es lo habitual. */
export function rangoDe(cat: Catalogo, que: Rango['que'], producto: string, fecha: string, mercado: string, moneda = ''): Rango | null {
  return cat.rangos.find((r) => r.que === que && r.producto === producto && (!r.mercado || r.mercado === mercado) && (que === 'cantidad' || r.moneda === moneda) && !!r.autoriza.trim() && !!r.respaldo.trim() && vigenteEn(r, fecha)) ?? null;
}
export function fueraDeRango(r: Rango | null, n: number | null): string { return !r || n === null ? '' : r.minimo !== null && n < r.minimo ? `por debajo de ${cifra(r.minimo)}` : r.maximo !== null && n > r.maximo ? `por encima de ${cifra(r.maximo)}` : ''; }
/** Compara lo facturado con otra fuente. tolerancia: el porcentaje que autorizó Gerencia; sin él, cualquier diferencia se avisa. */
export function comparar(fuente: string, facturado: number, otra: number, tolerancia: number | null): Alerta | null {
  const p = otra ? (Math.abs(facturado - otra) / otra) * 100 : Infinity; return p <= (tolerancia ?? 0) + 1e-9 ? null : { regla: 'fuentes', texto: `La factura suma ${cifra(facturado)} kg y ${fuente}, ${cifra(otra)} kg` };
}

const cadena = (x: unknown) => (typeof x === 'string' ? x.slice(0, 500) : ''); const numero = (x: unknown) => (typeof x === 'number' && Number.isFinite(x) ? x : null); const lista = (x: unknown) => (Array.isArray(x) ? x.filter((y): y is Record<string, unknown> => !!y && typeof y === 'object') : []);
export const FORMATO = 'catalogo-gd-1'; export const enArchivo = (c: Catalogo, cuando: string): string => JSON.stringify({ formato: FORMATO, aviso: 'PRIVADO: queda en este equipo.', guardado: cuando, ...c }, null, 1);
/** Abre un catálogo guardado. Un archivo que no es de este programa, o un dato que falta, se rechaza: no se completa. */
export function deArchivo(t: string): Catalogo {
  let x: Record<string, unknown>; try { x = JSON.parse(t) as Record<string, unknown>; } catch { throw new Error('Ese archivo no es un catálogo de este programa.'); } if (x?.formato !== FORMATO) throw new Error('Ese archivo no es un catálogo de este programa.'); const de = (r: Record<string, unknown>) => ({ desde: cadena(r.desde), hasta: cadena(r.hasta), respaldo: cadena(r.respaldo), autoriza: cadena(r.autoriza) });
  const equivalencias = lista(x.equivalencias).flatMap((r): Equivalencia[] => { const k = numero(r.kilos); const u = r.unidad; return k && k > 0 && (u === 'quintal' || u === 'bolsa' || u === 'big_bag' || u === 'litro') ? [{ unidad: u, producto: denominacion(cadena(r.producto)), kilos: k, ...de(r) }] : []; });
  const clases = lista(x.clases).flatMap((r): Clasificado[] => { const c = cadena(r.clase); return c in CLASE ? [{ producto: denominacion(cadena(r.producto)), clase: c as Clasificado['clase'], desde: cadena(r.desde), autoriza: cadena(r.autoriza) }] : []; });
  const rangos = lista(x.rangos).flatMap((r): Rango[] => (r.que === 'precio' || r.que === 'cantidad' ? [{ que: r.que, producto: denominacion(cadena(r.producto)), mercado: cadena(r.mercado), moneda: cadena(r.moneda), minimo: numero(r.minimo), maximo: numero(r.maximo), ...de(r) }] : []));
  const correcciones = lista(x.correcciones).filter((r) => typeof r.cuf === 'string' && numero(r.renglon) && numero(r.kilos) && lista(r.pasos).length) as unknown as Correccion[]; return { equivalencias, clases, rangos, correcciones };
}
