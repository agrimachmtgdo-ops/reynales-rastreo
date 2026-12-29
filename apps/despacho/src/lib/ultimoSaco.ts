/**
 * Último bulto de un lote con su peso real (decisión 5 de Gerencia). Puede pesar menos, igual o más que el nominal. La regla vive
 * en la base (20280821000200 y 20280826000100): aquí solo se lee lo escrito en la pantalla y se arma el texto. Sin peso escrito no se declara nada.
 */
import { leerKg } from './pesos.ts';

export const RESPALDOS = [{ id: 'ticket', nombre: 'Ticket de balanza' }, { id: 'foto', nombre: 'Foto' }, { id: 'referencia', nombre: 'Otra referencia' }] as const;
export type Declaracion = { kg_ultimo: number; respaldo_tipo: string; respaldo: string; kg_ultimo_confirmado?: true };

export interface UltimoSaco {
  id: string; lote_id: string; lote: string; producto: string; presentacion: string; origen: 'envasado' | 'carga' | 'venta_local' | 'lote'; unidades: number; kg_unidad: number;
  peso_bulto_kg: number; kg_nominal: number; kg_real: number; diferencia_kg: number; respaldo_tipo: string; respaldo: string; registrado_por: string | null; registrado_en: string;
  en_lote: boolean; salida: string | null; sobrante_kg: number; ajuste: 'pendiente' | 'aprobada' | 'rechazada' | null; ajuste_nota: string | null;
  estado: 'pendiente' | 'conciliado'; conciliado_por: string | null; conciliado_en: string | null; conciliacion_nota: string | null;
}
export const ORIGEN = { envasado: 'Al envasar', carga: 'Al cargar el camión', venta_local: 'Al cargar una venta local', lote: 'Declarado en el lote' } as const;
export const kg1 = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
/** Peso muy lejos del nominal: la base pide confirmarlo (más de 10 % por encima o menos de la décima parte). Más del doble no se acepta. */
export const muyDistinto = (ultimo: number | null, nominal: number) => ultimo != null && ultimo > 0 && ultimo <= nominal * 2 && (ultimo > nominal * 1.1 || ultimo < nominal * 0.1);

/** Lee kg_ultimo, respaldo_tipo, respaldo y ultimo_confirmado (con el sufijo del lote, si lo hay). null: no se declaró. */
export function leerUltimo(leer: (campo: string) => unknown, sufijo = ''): { ok: true; datos: Declaracion | null } | { ok: false; error: string; campo: string } {
  const v = (k: string) => { const x = leer(k + sufijo); return typeof x === 'string' ? x.trim() : ''; };
  const kg = leerKg(v('kg_ultimo'));
  const respaldo = v('respaldo');
  if (kg === null) return respaldo ? { ok: false, error: 'Escriba cuánto pesó el último bulto o borre su respaldo.', campo: `kg_ultimo${sufijo}` } : { ok: true, datos: null };
  if (!Number.isFinite(kg) || kg <= 0) return { ok: false, error: 'Revise el peso del último bulto: tiene que ser mayor que cero.', campo: `kg_ultimo${sufijo}` };
  if (respaldo.length < 3) return { ok: false, error: 'Escriba el respaldo del peso del último bulto (número de ticket, foto o referencia).', campo: `respaldo${sufijo}` };
  return { ok: true, datos: { kg_ultimo: kg, respaldo_tipo: v('respaldo_tipo') || 'ticket', respaldo: respaldo.slice(0, 150), ...(v('ultimo_confirmado') === 'si' ? { kg_ultimo_confirmado: true as const } : {}) } };
}

/** Kilos de un registro con el peso real de su último bulto, menor o mayor; sin peso válido, el nominal. */
export const kgConUltimo = (unidades: number, nominal: number, ultimo: number | null) =>
  unidades * nominal - (ultimo != null && unidades > 0 && ultimo > 0 && ultimo <= nominal * 2 ? nominal - ultimo : 0);

/** Qué le falta a una declaración para poder conciliarse. sobrante_kg: positivo, al lote le sobran kilos; negativo, le faltan. */
export function pasoSiguiente(u: Pick<UltimoSaco, 'estado' | 'sobrante_kg' | 'ajuste'>): 'conciliado' | 'aprobar' | 'ajustar' | 'conciliar' {
  if (u.estado === 'conciliado') return 'conciliado';
  if (u.ajuste === 'pendiente') return 'aprobar';
  return Number(u.sobrante_kg) !== 0 ? 'ajustar' : 'conciliar';
}
