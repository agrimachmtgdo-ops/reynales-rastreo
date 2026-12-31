import 'server-only';
import { cache } from 'react';
import { contextoCalidad } from '@/lib/calidadOperativaServidor';
import { faltaModulo, TOLERANCIA_TARDIA_MIN } from '@/lib/calidadOperativa';

export interface PermisosAnalisis { lee: boolean; registra: boolean; recepcion: boolean; autoriza: boolean; gerencia: boolean }

/** Quién mira, qué puede hacer y si la base ya tiene Análisis. Sin él se conservan las pantallas anteriores. */
export const contextoAnalisis = cache(async () => {
  const c = await contextoCalidad();
  const { data, error } = await c.supabase.rpc('ana_permisos');
  const p = (data ?? {}) as Partial<PermisosAnalisis & { tolerancia: number | null }>;
  return { ...c, hay: !faltaModulo(error), p: { lee: !!p.lee, registra: !!p.registra, recepcion: !!p.recepcion, autoriza: !!p.autoriza, gerencia: !!p.gerencia } as PermisosAnalisis, tolerancia: Number(p.tolerancia ?? TOLERANCIA_TARDIA_MIN) };
});

/** Nombres de quienes figuran en registros de Análisis, y nada más de esas personas. */
export const nombresAnalisis = cache(async (): Promise<Record<string, string>> => {
  const { supabase } = await contextoAnalisis();
  const { data } = await supabase.rpc('ana_responsables');
  return Object.fromEntries(((data ?? []) as { id: string; nombre: string }[]).map((u) => [u.id, u.nombre]));
});
export const quien = (nombres: Record<string, string>, id: unknown, vacio = 'Sin nombre registrado') => (typeof id === 'string' && nombres[id]) || vacio;
