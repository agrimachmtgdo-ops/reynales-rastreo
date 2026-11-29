'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Tipo de cambio del dólar para el costo del flete (solo el administrador). */
export async function fijarTipoCambio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('tipo_cambio');
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v.trim().replace(',', '.')) : NaN;
  if (!Number.isFinite(n) || n < 1 || n > 50) {
    return { ok: false, mensaje: 'Escriba los bolivianos por dólar, por ejemplo 6,96.', campo: 'tipo_cambio', errorCampo: 'Entre 1 y 50.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tipo_cambio_usd', { p_valor: n });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Falta aplicar la migración del costo del flete en Supabase.' : error.message };
  }
  revalidatePath('/reportes', 'layout');
  return { ok: true, mensaje: 'Tipo de cambio guardado. Los costos en dólares se recalculan con este valor.' };
}
