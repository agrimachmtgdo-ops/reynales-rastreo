import type { SupabaseClient } from '@supabase/supabase-js';
import { fechaHoraBo } from './fechas.ts';

/** Registros guardados después de ajustar un conteo, de hechos ocurridos antes de su hora de corte. */
export type EstadoConciliacion = 'pendiente' | 'compensada' | 'no_incluida' | 'reemplazada' | 'sin_efecto';
export interface ConciliacionConteo {
  id: string; estado: EstadoConciliacion; detalle: string; silo_id: string | null; ubicacion: string | null; tipo_conteo: string;
  corte: string; contado_kg: number; sistema_kg: number; ajuste_kg: number; ajuste_en: string; ajuste_por: string | null;
  efectiva_desde: string | null; efectiva_hasta: string | null; registrado_en: string | null; registrado_por: string | null;
  movido_kg: number; al_corte_kg: number; provisional_kg: number; sin_aplicar_kg: number; supera_ajuste: boolean;
  /** Con la migración 20280827000100; antes no llegan. */
  ajuste_original_kg?: number | null; acumulado_kg?: number | null; sentido_contrario?: boolean; aprobo_ajuste?: boolean;
  lotes: { lote: string; tardio_kg: number; provisional_kg: number }[];
  creado_en: string; resuelto_en: string | null; resuelto_por: string | null; motivo: string | null; propio: boolean; puede_resolver: boolean;
}
export interface TardioPosible { ubicacion: string; tipo_conteo: string; corte: string; aplicado_en: string; ajuste_kg: number; tardio_kg: number; registros: number; ultimo_en: string }

export const TIPO_CONTEO_AJUSTADO: Record<string, string> = { conteo: 'Conteo de silo', cierre: 'Cierre de lote', quincena: 'Corte quincenal', lote: 'Conteo de lote' };
export const ESTADO_CONCILIACION: Record<EstadoConciliacion, { texto: string; clase: string }> = {
  pendiente: { texto: 'Pendiente', clase: 'oro' }, compensada: { texto: 'El conteo ya lo incluía', clase: 'verde' }, no_incluida: { texto: 'El conteo no lo incluía', clase: 'verde' },
  reemplazada: { texto: 'Reemplazada por otro conteo', clase: '' }, sin_efecto: { texto: 'Sin efecto', clase: '' },
};

/** Sin la migración o sin permiso devuelve listas vacías: la pantalla sigue como antes. */
export async function leerConciliaciones(supabase: SupabaseClient): Promise<{ lista: ConciliacionConteo[]; posibles: TardioPosible[] }> {
  const [a, b] = await Promise.all([supabase.rpc('conciliaciones_conteo_lista', { p_resueltas: true }), supabase.rpc('conteo_tardio_posibles')]);
  return { lista: Array.isArray(a.data) ? a.data : [], posibles: Array.isArray(b.data) ? b.data : [] };
}

/** «02/03/2027 06:00 a 14:00»; con otro día al final se escribe completo. */
export function horaEfectiva(c: Pick<ConciliacionConteo, 'efectiva_desde' | 'efectiva_hasta'>): string {
  const a = fechaHoraBo(c.efectiva_desde ?? c.efectiva_hasta), b = fechaHoraBo(c.efectiva_hasta ?? c.efectiva_desde);
  if (a === b) return a;
  return a.slice(0, 10) === b.slice(0, 10) ? `${a} a ${b.slice(11)}` : `${a} a ${b}`;
}

/** Silos o lotes con saldo provisional, para avisar donde se consultan existencias. */
export function ubicacionesProvisionales(lista: ConciliacionConteo[]): string[] {
  return [...new Set(lista.filter((c) => c.estado === 'pendiente').map((c) => c.ubicacion ?? 'sin ubicación'))].sort((a, b) => a.localeCompare(b, 'es', { numeric: true }));
}

const kg = (n: number) => { const e = Math.round(Number(n)); return e === 0 ? '0' : `${e > 0 ? '+' : '−'}${Math.abs(e).toLocaleString('es-BO')}`; };

/** Aviso para quien revisa cuando lo tardío supera el ajuste del conteo o va en sentido contrario. */
export function avisoTardio(c: Pick<ConciliacionConteo, 'supera_ajuste' | 'sentido_contrario' | 'acumulado_kg' | 'ajuste_original_kg'>): string | null {
  if (!c.supera_ajuste && !c.sentido_contrario) return null;
  const compruebe = 'Compruebe la hora real y la cantidad antes de resolver.';
  if (c.acumulado_kg == null) return `El registro tardío supera el ajuste del conteo o va en sentido contrario. ${compruebe}`;
  if (Math.round(Number(c.ajuste_original_kg ?? 0)) === 0) return `El conteo se confirmó sin ajuste y después se guardaron ${kg(c.acumulado_kg)} kg ocurridos antes de contar. ${compruebe} El motivo es obligatorio.`;
  const que = [c.supera_ajuste && 'supera el ajuste del conteo', c.sentido_contrario && 'va en sentido contrario al ajuste'].filter(Boolean).join(' y ');
  return `Lo tardío acumulado (${kg(c.acumulado_kg)} kg) ${que} (${kg(c.ajuste_original_kg ?? 0)} kg). ${compruebe} El motivo es obligatorio.`;
}

/** Por qué quien mira no puede resolverla. */
export function porQueNoResuelve(c: Pick<ConciliacionConteo, 'estado' | 'puede_resolver' | 'propio' | 'aprobo_ajuste'>): string | null {
  if (c.estado !== 'pendiente' || c.puede_resolver) return null;
  if (c.aprobo_ajuste) return 'La resuelve una persona distinta de quien confirmó el conteo o aprobó su ajuste.';
  return c.propio ? 'La resuelve una persona distinta de quien guardó el registro tardío.' : 'La resuelve quien aprueba los ajustes de esta ubicación, gerencia o el administrador.';
}
