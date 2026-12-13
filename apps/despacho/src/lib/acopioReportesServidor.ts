import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { todasLasFilas } from '@/lib/paginar';
import { faltaMigracion } from '@/lib/acopioPagosServidor';
import { leerTablero, normalizarFilas, type FiltrosAcopio, type ReporteAcopio, type TableroAcopio } from '@/lib/acopioReportes';
import type { DatosReporte } from '@/lib/acopioReportesHojas';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Error = { code?: string; message?: string } | null;

/**
 * Fase 1 · E · Lecturas de los reportes del acopio. Todo sale de funciones de solo lectura de la base
 * (migración 20271010000100), que exigen el módulo prendido y el permiso de cada reporte. Sin la migración
 * (panel publicado antes), sinMigracion = true y la página lo avisa.
 */

export type OpcionesReportes = {
  productores: { id: string; nombre: string; codigo: string; zona: string | null; municipio: string | null }[];
  zonas: string[];
  calibres: { id: string; codigo: string; nombre: string }[];
};

const FUNCION: Record<ReporteAcopio, string> = {
  recepcion: 'reporte_acopio_recepcion', calidad: 'reporte_acopio_calidad', microlotes: 'reporte_acopio_microlotes',
  liquidaciones: 'reporte_acopio_liquidaciones', pagos: 'reporte_acopio_pagos', saldos: 'reporte_acopio_saldos',
};

async function filasDe<T>(supabase: Cliente, reporte: ReporteAcopio, f: FiltrosAcopio): Promise<{ filas: T[]; error: Error }> {
  const args = reporte === 'saldos'
    ? { p_proveedor: f.productor, p_zona: f.zona }
    : { p_desde: f.desde, p_hasta: f.hasta, p_proveedor: f.productor, p_zona: f.zona, p_calibre: f.calibre };
  let error = null as Error;
  const { filas } = await todasLasFilas<unknown>(async (d, h) => {
    const r = await supabase.rpc(FUNCION[reporte], args).range(d, h);
    if (r.error) error = r.error;
    return { data: (r.data ?? null) as unknown[] | null, error: r.error };
  });
  return { filas: error ? [] : normalizarFilas<T>(reporte, filas), error };
}

/** Las filas del reporte pedido (acopio por período trae también los microlotes, para los kg por calibre). */
export async function leerDatosReporte(supabase: Cliente, f: FiltrosAcopio): Promise<{ datos: DatosReporte | null; error: Error; sinMigracion: boolean }> {
  const fin = (datos: DatosReporte | null, error: Error) => ({ datos: error ? null : datos, error, sinMigracion: faltaMigracion(error) });
  switch (f.reporte) {
    case 'recepcion': {
      const [b, m] = await Promise.all([filasDe(supabase, 'recepcion', f), filasDe(supabase, 'microlotes', f)]);
      return fin({ reporte: 'recepcion', filas: b.filas as never, microlotes: m.filas as never }, b.error ?? m.error);
    }
    default: {
      const r = await filasDe(supabase, f.reporte, f);
      return fin({ reporte: f.reporte, filas: r.filas } as DatosReporte, r.error);
    }
  }
}

/** Productores, zonas y calibres para los filtros. */
export async function leerOpcionesReportes(supabase: Cliente): Promise<{ opciones: OpcionesReportes; error: Error }> {
  const { data, error } = await supabase.rpc('opciones_reportes_acopio');
  const o = (data ?? {}) as Partial<OpcionesReportes>;
  return { opciones: { productores: o.productores ?? [], zonas: o.zonas ?? [], calibres: o.calibres ?? [] }, error };
}

/** Cifras del tablero de la página del acopio; null si no se pueden leer (sin la migración, el tablero no sale). */
export async function leerTableroAcopio(supabase: Cliente): Promise<TableroAcopio | null> {
  const { data, error } = await supabase.rpc('tablero_acopio');
  return error ? null : leerTablero(data);
}

/** Nombre de quien emite (para el título del Excel). */
export async function nombreEmisor(supabase: Cliente): Promise<string> {
  const { data: u } = await supabase.auth.getUser();
  if (!u.user) return '—';
  const { data } = await supabase.from('usuarios').select('nombre').eq('id', u.user.id).maybeSingle();
  return (data as { nombre: string | null } | null)?.nombre || u.user.email || '—';
}
