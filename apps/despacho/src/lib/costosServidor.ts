import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerCamiones, type CamionCosto } from './costos';
import { leerViajes, type EstadoViaje, type ViajeCosto } from './viajes';

export const TIPO_CAMBIO_INICIAL = 6.96;

/**
 * Costo del flete de los camiones que salieron en el período (rpc reporte_costos, R2a).
 * «falta» indica que la migración del costo del flete aún no está aplicada.
 */
export async function cargarCostos(desde: string, hasta: string): Promise<{
  camiones: CamionCosto[]; tipoCambio: number; error?: string; falta?: boolean;
}> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reporte_costos', { p_desde: desde, p_hasta: hasta });
  if (error) {
    const falta = error.message.includes('Could not find the function') || error.code === 'PGRST202';
    return { camiones: [], tipoCambio: TIPO_CAMBIO_INICIAL, falta, error: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error) };
  }
  const d = (data ?? {}) as { tipo_cambio?: number; camiones?: unknown };
  return { camiones: leerCamiones(d.camiones), tipoCambio: Number(d.tipo_cambio ?? TIPO_CAMBIO_INICIAL) || TIPO_CAMBIO_INICIAL };
}

/** Viajes que salieron en el período (fecha de carga), con su costo (rpc viajes_costos, R7a). */
export async function cargarViajes(desde: string, hasta: string, transportista?: string, estado: EstadoViaje = 'todos'): Promise<{
  viajes: ViajeCosto[]; tipoCambio: number; error?: string; falta?: boolean;
}> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('viajes_costos', { p_desde: desde, p_hasta: hasta, p_transportista: transportista ?? null, p_estado: estado });
  if (error) {
    const falta = error.message.includes('Could not find the function') || error.code === 'PGRST202';
    return { viajes: [], tipoCambio: TIPO_CAMBIO_INICIAL, falta, error: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error) };
  }
  const d = (data ?? {}) as { tipo_cambio?: number; viajes?: unknown };
  return { viajes: leerViajes(d.viajes), tipoCambio: Number(d.tipo_cambio ?? TIPO_CAMBIO_INICIAL) || TIPO_CAMBIO_INICIAL };
}
