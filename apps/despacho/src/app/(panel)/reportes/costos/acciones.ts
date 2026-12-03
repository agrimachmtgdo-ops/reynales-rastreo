'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/** Tipo de cambio del dólar de un día, solo de referencia (solo el administrador). */
export async function fijarTipoCambio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('tipo_cambio');
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v.trim().replace(',', '.')) : NaN;
  if (!Number.isFinite(n) || n < 1 || n > 50) {
    return { ok: false, mensaje: 'Escriba los bolivianos por dólar, por ejemplo 6,96.', campo: 'tipo_cambio', errorCampo: 'Entre 1 y 50.' };
  }
  const fecha = f.get('fecha');
  if (typeof fecha !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(fecha)) {
    return { ok: false, mensaje: 'Elija la fecha del tipo de cambio.', campo: 'fecha', errorCampo: 'Falta la fecha.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tipo_cambio_dia', { p_fecha: fecha, p_valor: n });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Falta aplicar la migración del tipo de cambio diario en Supabase.' : error.message };
  }
  revalidatePath('/reportes', 'layout');
  return { ok: true, mensaje: 'Tipo de cambio guardado. Solo cambia la referencia en dólares de los viajes de ese día.' };
}
