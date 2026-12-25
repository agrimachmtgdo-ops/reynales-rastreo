/**
 * CAIPJ-01 y 03. Los tres productos del informe quincenal, cómo se los reconoce, y en qué estado está su precio de referencia. La misma regla está en la base.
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
/** Una instrucción verbal se registra y sirve para comparar en un borrador. Solo «aprobado» sirve para aprobar un formulario. */
export type EstadoPrecio = 'historica' | 'verbal' | 'respaldado' | 'validado' | 'aprobado' | 'sustituido';
export const ESTADO_PRECIO: Record<EstadoPrecio, string> = { historica: 'Referencia histórica', verbal: 'Instrucción verbal pendiente de respaldo', respaldado: 'Respaldo documental recibido', validado: 'Validado por Contabilidad', aprobado: 'Aprobado por Gerencia', sustituido: 'Vencido o sustituido' };
/** fuente: de dónde salió antes de tener documento. valida y autoriza: quién de Contabilidad y quién de Gerencia, siempre dos personas. */
export interface PrecioReferencia { estado: EstadoPrecio; fuente: string; valida: string; codigo: CodigoCaipj; desde: string; hasta: string; moneda: 'BOB' | 'USD'; unidad: 'TM' | 'KG'; operacion: 'venta_nacional' | 'exportacion'; valor: number; respaldo: string; autoriza: string }
/** Con qué respaldo se resolvió si el formulario lleva el precio de la factura o el de referencia. codigo vacío: los tres productos. */
export interface Criterio { codigo: CodigoCaipj | ''; precio: 'fiscal' | 'referencia'; desde: string; hasta: string; respaldo: string; autoriza: string }
export interface CatalogoCaipj { correspondencias: Correspondencia[]; precios: PrecioReferencia[]; criterios: Criterio[] }

const ORDEN = 'Instrucción de Gerencia del 24 de diciembre de 2026, punto 10.2'; const autorizados: [CodigoCaipj, string[]][] = [
  ['CAIPJ-HIS', ['Harina integral de soya', 'Harina de soya integral extrusada', 'Harina integral extrusada de soya', 'HIS', 'HIS-EXT']], ['CAIPJ-ACS', ['Aceite crudo de soya', 'Aceite de soya']], ['CAIPJ-EXP', ['Expeller de soya', 'Expeller de soya por prensado mecánico']]];
/** Los nombres que autorizó Gerencia. Sin precios: cada uno se carga con su respaldo. */
export const INICIAL: CatalogoCaipj = { correspondencias: autorizados.flatMap(([codigo, ts]) => ts.map((t): Correspondencia => ({ texto: denominacion(t), codigo, respaldo: ORDEN, autoriza: 'Gerencia' }))), precios: [], criterios: [] };

export interface Identificado { situacion: 'incluido' | 'excluido' | 'por_validar'; codigo: CodigoCaipj | ''; por: string }
const TRANSFORMADA = /\b(HARINA|ACEITE|EXPELLER|TORTA|CASCARILLA|PELLETS?)\b/; const DE_OTRO = /\b(MANI|SESAMO|AJONJOLI|MAIZ|GIRASOL|TRIGO|CHIA|POROTO|MUNGO|FREJOL|SORGO|ARROZ)\b/;
export function identificar(texto: string, clase: Clase, cat: CatalogoCaipj): Identificado {
  if (esServicio(clase)) return { situacion: 'excluido', codigo: '', por: 'Es un servicio' }; const d = denominacion(texto); const c = cat.correspondencias.filter((x) => x.texto === d && !!x.autoriza.trim() && !!x.respaldo.trim()).at(-1); if (c) return { situacion: c.codigo ? 'incluido' : 'excluido', codigo: c.codigo, por: 'Nombre autorizado' };
  const soya = /\bSOYA\b/.test(d); if ((soya && TRANSFORMADA.test(d)) || /\b(HIS|ACS|HES)\b/.test(d) || (/\b(HARINA|ACEITE|EXPELLER|TORTA|INTEGRAL)\b/.test(d) && !DE_OTRO.test(d))) return { situacion: 'por_validar', codigo: '', por: '' };
  return { situacion: 'excluido', codigo: '', por: soya ? 'Soya sin transformar: va en los controles de grano' : 'No es un producto del informe' };
}
const mismo = (a: string, b: string) => denominacion(a) === denominacion(b);
/** El estado que de verdad sostienen sus datos: un archivo editado a mano no convierte en aprobado lo que no tiene documento, o lo que validó y aprobó la misma persona. */
export function estadoReal(p: PrecioReferencia): EstadoPrecio | null {
  if (p.estado === 'sustituido') return 'sustituido'; const doc = p.respaldo.trim().length >= 5; if (!doc) return p.fuente.trim().length < 5 ? null : p.estado === 'historica' ? 'historica' : 'verbal'; if (p.estado === 'historica' || p.estado === 'verbal' || p.estado === 'respaldado' || !p.valida.trim()) return 'respaldado'; return p.estado === 'aprobado' && !!p.autoriza.trim() && !mismo(p.valida, p.autoriza) ? 'aprobado' : 'validado';
}
/** El precio de referencia de ese día, por tonelada, con su estado. Uno sin aprobar se muestra para comparar, y quien lo usa tiene que decirlo. */
export function precioDe(cat: CatalogoCaipj, codigo: CodigoCaipj, fecha: string, operacion: PrecioReferencia['operacion'] = 'venta_nacional'): (PrecioReferencia & { valor_tm: number }) | null {
  const p = cat.precios.filter((x) => x.codigo === codigo && x.operacion === operacion && x.valor > 0 && !!x.hasta && vigenteEn(x, fecha) && !['sustituido', null].includes(estadoReal(x))).at(-1); return p ? { ...p, estado: estadoReal(p)!, valor_tm: p.unidad === 'KG' ? p.valor * 1000 : p.valor } : null;
}
/** Qué precio se declara ese día. Sin una decisión con documento y autorizada por Gerencia, no hay ninguna. */
export const criterioDe = (cat: CatalogoCaipj, codigo: CodigoCaipj, fecha: string): Criterio | null => { const v = cat.criterios.filter((x) => (!x.codigo || x.codigo === codigo) && !!x.hasta && vigenteEn(x, fecha) && x.respaldo.trim().length >= 5 && !!x.autoriza.trim()); return v.filter((x) => x.codigo).at(-1) ?? v.at(-1) ?? null; };
/** Lo que le falta a ese precio para poder aprobar un formulario. */
export const FALTA_PRECIO: Record<Exclude<EstadoPrecio, 'aprobado' | 'sustituido'>, string> = { historica: 'es una referencia histórica', verbal: 'es una instrucción verbal pendiente de respaldo', respaldado: 'falta que lo valide Contabilidad', validado: 'falta que lo apruebe Gerencia' };

/** Va dentro del mismo archivo que el catálogo de unidades. Lo que falta, no se entiende o no tiene respaldo se descarta: no se completa. */
export const conCaipj = (archivo: string, c: CatalogoCaipj): string => JSON.stringify({ ...(JSON.parse(archivo) as object), caipj: c }, null, 1);
export function deCaipj(archivo: string): CatalogoCaipj {
  const x = (JSON.parse(archivo) as { caipj?: { correspondencias?: unknown; precios?: unknown; criterios?: unknown } }).caipj; const filas = (y: unknown) => (Array.isArray(y) ? (y as Record<string, unknown>[]).filter((r) => r && typeof r === 'object') : []); const t = (y: unknown) => (typeof y === 'string' ? y : ''); const dia = (y: unknown) => /^\d{4}-\d{2}-\d{2}$/.test(t(y)); if (!x) return structuredClone(INICIAL);
  const correspondencias = filas(x.correspondencias).flatMap((r): Correspondencia[] => (t(r.texto) && (r.codigo === '' || esCodigo(t(r.codigo))) ? [{ texto: denominacion(t(r.texto)), codigo: r.codigo as Correspondencia['codigo'], respaldo: t(r.respaldo), autoriza: t(r.autoriza) }] : []));
  const precios = filas(x.precios).flatMap((r): PrecioReferencia[] => (esCodigo(t(r.codigo)) && dia(r.desde) && dia(r.hasta) && typeof r.valor === 'number' && r.valor > 0 && (r.moneda === 'BOB' || r.moneda === 'USD') && (r.unidad === 'TM' || r.unidad === 'KG') && (r.operacion === 'venta_nacional' || r.operacion === 'exportacion') ? [{ estado: t(r.estado) in ESTADO_PRECIO ? (r.estado as EstadoPrecio) : 'respaldado', fuente: t(r.fuente), valida: t(r.valida), codigo: r.codigo as CodigoCaipj, desde: t(r.desde), hasta: t(r.hasta), moneda: r.moneda, unidad: r.unidad, operacion: r.operacion, valor: r.valor, respaldo: t(r.respaldo), autoriza: t(r.autoriza) }] : []));
  const criterios = filas(x.criterios).flatMap((r): Criterio[] => ((r.codigo === '' || esCodigo(t(r.codigo))) && (r.precio === 'fiscal' || r.precio === 'referencia') && dia(r.desde) && dia(r.hasta) ? [{ codigo: r.codigo as Criterio['codigo'], precio: r.precio, desde: t(r.desde), hasta: t(r.hasta), respaldo: t(r.respaldo), autoriza: t(r.autoriza) }] : []));
  return { correspondencias, precios, criterios };
}
/** Un precio nuevo: entra como referencia histórica, instrucción verbal o con su documento. No reemplaza a otro: primero hay que sustituirlo. */
export function conPrecio(c: CatalogoCaipj, p: PrecioReferencia): CatalogoCaipj {
  if (!(p.valor > 0)) throw new Error('Escriba el precio.'); if (!p.desde || !p.hasta || p.hasta < p.desde || p.desde.slice(0, 4) !== p.hasta.slice(0, 4)) throw new Error('Escriba desde y hasta cuándo rige, dentro de la misma gestión.');
  if (p.estado !== 'historica' && p.estado !== 'verbal' && p.estado !== 'respaldado') throw new Error('Un precio entra como referencia histórica, instrucción verbal o con su documento.'); if (p.estado === 'respaldado' ? p.respaldo.trim().length < 5 : p.fuente.trim().length < 5) throw new Error(p.estado === 'respaldado' ? 'Escriba qué comunicación o disposición del Ministerio lo respalda.' : 'Escriba de dónde sale: quién lo comunicó y cuándo, o de qué informe se tomó.');
  if (c.precios.some((x) => x.estado !== 'sustituido' && x.codigo === p.codigo && x.operacion === p.operacion && x.desde <= p.hasta && x.hasta >= p.desde)) throw new Error('Ya hay un precio de ese producto en esas fechas: complete ese o sustitúyalo.'); return { ...c, precios: [...c.precios, { ...p, respaldo: p.estado === 'respaldado' ? p.respaldo : '', valida: '', autoriza: '' }] };
}
/** Un paso por vez: documento, Contabilidad, Gerencia. dato: el documento, o el nombre de quien valida o aprueba, o el motivo al sustituir. */
export function avanzarPrecio(c: CatalogoCaipj, p: PrecioReferencia, a: EstadoPrecio, dato: string): CatalogoCaipj {
  const de = estadoReal(p); const d = dato.trim(); const paso = a === 'sustituido' ? de !== 'sustituido' : (a === 'respaldado' && (de === 'historica' || de === 'verbal')) || (a === 'validado' && de === 'respaldado') || (a === 'aprobado' && de === 'validado'); if (!paso) throw new Error('Ese precio no puede pasar a ese estado.');
  if (a === 'respaldado' && d.length < 5) throw new Error('Escriba qué documento del Ministerio lo respalda.'); if (a === 'sustituido' && d.length < 5) throw new Error('Escriba el motivo.'); if (!d) throw new Error(a === 'validado' ? 'Escriba quién de Contabilidad lo valida.' : 'Escriba quién de Gerencia lo aprueba.'); if (a === 'aprobado' && mismo(d, p.valida)) throw new Error('Lo aprueba una persona distinta de la que lo validó.');
  const n: PrecioReferencia = { ...p, estado: a, ...(a === 'respaldado' ? { respaldo: d } : a === 'validado' ? { valida: d } : a === 'aprobado' ? { autoriza: d } : { fuente: `${p.fuente ? `${p.fuente}. ` : ''}Sustituido: ${d}` }) }; return { ...c, precios: c.precios.map((x) => (x === p ? n : x)) };
}
export function conCriterio(c: CatalogoCaipj, k: Criterio): CatalogoCaipj {
  if (!k.desde || !k.hasta || k.hasta < k.desde) throw new Error('Escriba desde y hasta cuándo rige.'); if (k.respaldo.trim().length < 5) throw new Error('Escriba qué documento resuelve la discrepancia.'); if (!k.autoriza.trim()) throw new Error('Escriba quién de Gerencia lo autoriza.');
  if (c.criterios.some((x) => (!x.codigo || !k.codigo || x.codigo === k.codigo) && x.desde <= k.hasta && x.hasta >= k.desde)) throw new Error('Ya hay una decisión para esas fechas: quítela primero.'); return { ...c, criterios: [...c.criterios, k] };
}
