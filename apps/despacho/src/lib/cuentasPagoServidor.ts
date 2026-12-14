import type { SupabaseClient } from '@supabase/supabase-js';
import { fechaCorta, periodoLibro, type CuentaPago } from './tesoreria';

/**
 * E2b · Lo que necesitan los formularios de pago de Acopio y Estiba: las cuentas o cajas activas de donde puede
 * salir el dinero y, si el libro todavía no empezó, la fecha desde la que la cuenta es obligatoria.
 * Sin la migración de E2b (o sin permiso) devuelve una lista vacía y el formulario sigue funcionando.
 */
export async function datosCuentaPago(supabase: SupabaseClient, hoy: string): Promise<{ cuentasPago: CuentaPago[]; inicioLibro: string | null }> {
  const [cue, cor] = await Promise.all([supabase.rpc('cuentas_para_pagos'), supabase.rpc('tesoreria_fecha_corte')]);
  const cuentasPago = (cue.error ? [] : (cue.data ?? [])) as CuentaPago[];
  const { inicio, abierto } = periodoLibro(hoy, (cor.data as string | null) ?? null);
  return { cuentasPago, inicioLibro: !abierto && inicio ? fechaCorta(inicio) : null };
}
