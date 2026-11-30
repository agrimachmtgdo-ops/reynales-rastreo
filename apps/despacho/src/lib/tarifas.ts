/** Formas de cobro del flete (catálogo tipos_tarifa): por camión o por peso (kg por unidad). */
export interface TipoTarifa {
  clave: string;
  nombre: string;
  /** Vacío = por camión (viaje); con valor = por peso (tonelada 1.000, bolsa 50, quintal 46). */
  kg_por_unidad: number | null;
  activo: boolean;
  orden: number;
}

/** Las formas de cobro iniciales: se usan si el catálogo aún no está o no se cargó. */
export const TIPOS_BASE: TipoTarifa[] = [
  { clave: 'viaje', nombre: 'viaje', kg_por_unidad: null, activo: true, orden: 1 },
  { clave: 'tonelada', nombre: 'tonelada', kg_por_unidad: 1000, activo: true, orden: 2 },
  { clave: 'bolsa', nombre: 'bolsa', kg_por_unidad: 50, activo: true, orden: 3 },
  { clave: 'qq', nombre: 'quintal', kg_por_unidad: 46, activo: true, orden: 4 },
];

export function tipoTarifa(clave: string | null | undefined, tipos: TipoTarifa[] = TIPOS_BASE): TipoTarifa | null {
  if (!clave) return null;
  return tipos.find((t) => t.clave === clave) ?? TIPOS_BASE.find((t) => t.clave === clave) ?? null;
}

/** «viaje», «tonelada», «bolsa de 50 kg», «quintal de 46 kg». */
export function nombreTipoTarifa(clave: string | null | undefined, tipos?: TipoTarifa[]): string {
  const t = tipoTarifa(clave, tipos);
  if (!t) return clave ?? '';
  const kg = t.kg_por_unidad == null ? null : Number(t.kg_por_unidad);
  return kg && kg !== 1000 ? `${t.nombre} de ${kg.toLocaleString('es-BO')} kg` : t.nombre;
}

/** Unidades de cobro en una tonelada (null = por camión). */
export function unidadesPorTonelada(clave: string | null | undefined, tipos?: TipoTarifa[]): number | null {
  const kg = tipoTarifa(clave, tipos)?.kg_por_unidad;
  return kg ? 1000 / Number(kg) : null;
}

/** Monto de una tarifa para un camión: por camión, o por peso con las toneladas (null si falta el peso). */
export function montoPorCamion(tarifa: number, clave: string | null | undefined, toneladas: number | null, tipos?: TipoTarifa[]): number | null {
  const u = unidadesPorTonelada(clave, tipos);
  if (u === null) return tarifa;
  return toneladas == null ? null : tarifa * toneladas * u;
}

/** Lee el catálogo (si la migración aún no está, usa las formas iniciales). */
export async function cargarTiposTarifa(supabase: { from: (t: string) => any }): Promise<TipoTarifa[]> {
  const { data, error } = await supabase.from('tipos_tarifa').select('clave, nombre, kg_por_unidad, activo, orden').order('orden');
  if (error || !data) return TIPOS_BASE;
  return (data as TipoTarifa[]).map((t) => ({ ...t, kg_por_unidad: t.kg_por_unidad == null ? null : Number(t.kg_por_unidad) }));
}
