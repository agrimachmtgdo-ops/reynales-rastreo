/**
 * CAIPJ-01. Los tres productos del informe quincenal, cómo se los reconoce y su precio de referencia. La misma regla está en la base (caipj__identificar).
 * Un nombre parecido no alcanza: lo que no está autorizado y podría ser uno de los tres lo valida una persona.
 */
import { denominacion, esServicio, type Clase } from '../catalogo/productos.ts';
import { vigenteEn } from '../catalogo/unidades.ts';

export type CodigoCaipj = 'CAIPJ-HIS' | 'CAIPJ-ACS' | 'CAIPJ-EXP';
/** sigla y anexo: los del formulario del Ministerio. La lista la fijó Gerencia y es cerrada. */
export const PRODUCTOS_CAIPJ: Record<CodigoCaipj, { nombre: string; sigla: string; anexo: string }> = { 'CAIPJ-HIS': { nombre: 'Harina integral de soya', sigla: 'HIS', anexo: '4.5' }, 'CAIPJ-ACS': { nombre: 'Aceite de soya', sigla: 'ACS', anexo: '4.3' }, 'CAIPJ-EXP': { nombre: 'Expeller de soya', sigla: 'HES', anexo: '4.6' } };
export const esCodigo = (x: string): x is CodigoCaipj => x in PRODUCTOS_CAIPJ;
/** codigo vacío: se decidió que ese nombre no es del informe. */
export interface Correspondencia { texto: string; codigo: CodigoCaipj | ''; respaldo: string; autoriza: string }
export interface PrecioReferencia { codigo: CodigoCaipj; desde: string; hasta: string; moneda: 'BOB' | 'USD'; unidad: 'TM' | 'KG'; operacion: 'venta_nacional' | 'exportacion'; valor: number; respaldo: string; autoriza: string }
export interface CatalogoCaipj { correspondencias: Correspondencia[]; precios: PrecioReferencia[] }

const ORDEN = 'Instrucción de Gerencia del 24 de diciembre de 2026, punto 10.2'; const autorizados: [CodigoCaipj, string[]][] = [
  ['CAIPJ-HIS', ['Harina integral de soya', 'Harina de soya integral extrusada', 'Harina integral extrusada de soya', 'HIS', 'HIS-EXT']], ['CAIPJ-ACS', ['Aceite crudo de soya', 'Aceite de soya']], ['CAIPJ-EXP', ['Expeller de soya', 'Expeller de soya por prensado mecánico']]];
/** Los nombres que autorizó Gerencia. Sin precios: cada uno se carga con su respaldo. */
export const INICIAL: CatalogoCaipj = { correspondencias: autorizados.flatMap(([codigo, ts]) => ts.map((t): Correspondencia => ({ texto: denominacion(t), codigo, respaldo: ORDEN, autoriza: 'Gerencia' }))), precios: [] };

export interface Identificado { situacion: 'incluido' | 'excluido' | 'por_validar'; codigo: CodigoCaipj | ''; por: string }
const TRANSFORMADA = /\b(HARINA|ACEITE|EXPELLER|TORTA|CASCARILLA|PELLETS?)\b/; const DE_OTRO = /\b(MANI|SESAMO|AJONJOLI|MAIZ|GIRASOL|TRIGO|CHIA|POROTO|MUNGO|FREJOL|SORGO|ARROZ)\b/;
export function identificar(texto: string, clase: Clase, cat: CatalogoCaipj): Identificado {
  if (esServicio(clase)) return { situacion: 'excluido', codigo: '', por: 'Es un servicio' }; const d = denominacion(texto); const c = cat.correspondencias.filter((x) => x.texto === d && !!x.autoriza.trim() && !!x.respaldo.trim()).at(-1); if (c) return { situacion: c.codigo ? 'incluido' : 'excluido', codigo: c.codigo, por: 'Nombre autorizado' };
  const soya = /\bSOYA\b/.test(d); if ((soya && TRANSFORMADA.test(d)) || /\b(HIS|ACS|HES)\b/.test(d) || (/\b(HARINA|ACEITE|EXPELLER|TORTA|INTEGRAL)\b/.test(d) && !DE_OTRO.test(d))) return { situacion: 'por_validar', codigo: '', por: '' };
  return { situacion: 'excluido', codigo: '', por: soya ? 'Soya sin transformar: va en los controles de grano' : 'No es un producto del informe' };
}
/** El precio de referencia de ese día, por tonelada. Sin uno autorizado no se usa ninguno. */
export function precioDe(cat: CatalogoCaipj, codigo: CodigoCaipj, fecha: string, operacion: PrecioReferencia['operacion'] = 'venta_nacional'): (PrecioReferencia & { valor_tm: number }) | null {
  const p = cat.precios.filter((x) => x.codigo === codigo && x.operacion === operacion && x.valor > 0 && !!x.hasta && vigenteEn(x, fecha) && !!x.autoriza.trim() && x.respaldo.trim().length >= 5).at(-1); return p ? { ...p, valor_tm: p.unidad === 'KG' ? p.valor * 1000 : p.valor } : null;
}

/** Va dentro del mismo archivo que el catálogo de unidades. Lo que falta, no se entiende o no tiene respaldo se descarta: no se completa. */
export const conCaipj = (archivo: string, c: CatalogoCaipj): string => JSON.stringify({ ...(JSON.parse(archivo) as object), caipj: c }, null, 1);
export function deCaipj(archivo: string): CatalogoCaipj {
  const x = (JSON.parse(archivo) as { caipj?: { correspondencias?: unknown; precios?: unknown } }).caipj; const filas = (y: unknown) => (Array.isArray(y) ? (y as Record<string, unknown>[]).filter((r) => r && typeof r === 'object') : []); const t = (y: unknown) => (typeof y === 'string' ? y : ''); const dia = (y: unknown) => /^\d{4}-\d{2}-\d{2}$/.test(t(y)); if (!x) return structuredClone(INICIAL);
  const correspondencias = filas(x.correspondencias).flatMap((r): Correspondencia[] => (t(r.texto) && (r.codigo === '' || esCodigo(t(r.codigo))) ? [{ texto: denominacion(t(r.texto)), codigo: r.codigo as Correspondencia['codigo'], respaldo: t(r.respaldo), autoriza: t(r.autoriza) }] : []));
  const precios = filas(x.precios).flatMap((r): PrecioReferencia[] => (esCodigo(t(r.codigo)) && dia(r.desde) && dia(r.hasta) && typeof r.valor === 'number' && r.valor > 0 && (r.moneda === 'BOB' || r.moneda === 'USD') && (r.unidad === 'TM' || r.unidad === 'KG') && (r.operacion === 'venta_nacional' || r.operacion === 'exportacion') ? [{ codigo: r.codigo as CodigoCaipj, desde: t(r.desde), hasta: t(r.hasta), moneda: r.moneda, unidad: r.unidad, operacion: r.operacion, valor: r.valor, respaldo: t(r.respaldo), autoriza: t(r.autoriza) }] : []));
  return { correspondencias, precios };
}
/** Un precio nuevo. No reemplaza a otro: si dos rigen el mismo día, primero hay que ponerle fecha final al anterior. */
export function conPrecio(c: CatalogoCaipj, p: PrecioReferencia): CatalogoCaipj {
  if (!(p.valor > 0)) throw new Error('Escriba el precio.'); if (!p.desde || !p.hasta || p.hasta < p.desde || p.desde.slice(0, 4) !== p.hasta.slice(0, 4)) throw new Error('Escriba desde y hasta cuándo rige, dentro de la misma gestión.'); if (p.respaldo.trim().length < 5) throw new Error('Escriba qué comunicación o disposición del Ministerio lo respalda.'); if (!p.autoriza.trim()) throw new Error('Escriba quién de Gerencia lo autoriza.');
  if (c.precios.some((x) => x.codigo === p.codigo && x.operacion === p.operacion && x.desde <= p.hasta && x.hasta >= p.desde)) throw new Error('Ya hay un precio de ese producto en esas fechas. Quítelo o cambie las fechas.'); return { ...c, precios: [...c.precios, p] };
}
