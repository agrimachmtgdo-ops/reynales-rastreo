import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { faltaMigracion } from '@/lib/acopioPagosServidor';
import { leerResumen, leerTablero, type DatosReporte, type FiltrosAcopio, type ReporteAcopio, type TableroAcopio } from '@/lib/acopioReportes';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Error = { code?: string; message?: string } | null;

/**
 * Fase 1 · E · Lecturas de los reportes del acopio. Todo sale de funciones de solo lectura de la base
 * (migración 20271010000100), que exigen el módulo prendido y el permiso de cada reporte. Cada lectura es UNA llamada:
 * el resumen (agrupaciones y totales calculados en la base, con las primeras filas del detalle) para la pantalla, y
 * además el detalle completo (un arreglo jsonb, con tope de filas) para el Excel y el CSV. Sin la migración (panel
 * publicado antes), sinMigracion = true y la página lo avisa.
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

/** Filas del detalle que trae la pantalla (el resto, en el Excel y el CSV). */
export const FILAS_PANTALLA = 300;

const argsResumen = (f: FiltrosAcopio, filas: number) => ({
  p_reporte: f.reporte, p_desde: f.reporte === 'saldos' ? null : f.desde, p_hasta: f.reporte === 'saldos' ? null : f.hasta,
  p_proveedor: f.productor, p_zona: f.zona, p_calibre: f.calibre, p_agrupar: f.agrupar, p_filas: filas,
});

type Lectura = { datos: DatosReporte | null; error: Error; sinMigracion: boolean };
const fin = (datos: DatosReporte | null, error: Error): Lectura => ({ datos: error ? null : datos, error, sinMigracion: faltaMigracion(error) });

/** Lo que muestra la pantalla: el resumen del reporte con sus primeras FILAS_PANTALLA filas (una llamada). */
export async function leerResumenReporte(supabase: Cliente, f: FiltrosAcopio): Promise<Lectura> {
  const { data, error } = await supabase.rpc('resumen_reporte_acopio', argsResumen(f, FILAS_PANTALLA));
  return fin(error ? null : leerResumen(f.reporte, data), error);
}

/** Para el Excel y el CSV: el resumen (sin filas) y el detalle completo (una llamada cada uno, un arreglo jsonb). */
export async function leerReporteCompleto(supabase: Cliente, f: FiltrosAcopio): Promise<Lectura> {
  const args = f.reporte === 'saldos'
    ? { p_proveedor: f.productor, p_zona: f.zona }
    : { p_desde: f.desde, p_hasta: f.hasta, p_proveedor: f.productor, p_zona: f.zona, p_calibre: f.calibre };
  const [r, d] = await Promise.all([supabase.rpc('resumen_reporte_acopio', argsResumen(f, 0)), supabase.rpc(FUNCION[f.reporte], args)]);
  const error = (d.error ?? r.error) as Error;
  return fin(error ? null : leerResumen(f.reporte, r.data, Array.isArray(d.data) ? d.data : []), error);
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
