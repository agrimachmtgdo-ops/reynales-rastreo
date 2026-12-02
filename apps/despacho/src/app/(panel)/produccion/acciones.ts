'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Resultado } from '../misiones/acciones';

/** PRODUCCIÓN, ALMACÉN, LOGÍSTICA O ADMINISTRADOR: marca un día sin producción. */
export async function marcarParada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = String(f.get('fecha') ?? '').trim();
  const motivo = String(f.get('motivo') ?? '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, mensaje: 'Elija el día de la parada.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!motivo) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Ej. Domingo sin turno, Mantenimiento, Feriado.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('paradas_planta').insert({ fecha, motivo: motivo.slice(0, 120) });
  if (error) {
    const mensaje = error.code === '23505' ? 'Ese día ya está marcado como parada.'
      : error.code === '42501' ? 'No tiene permiso para marcar paradas.' : error.message;
    return { ok: false, mensaje, campo: error.code === '23505' ? 'fecha' : undefined, errorCampo: error.code === '23505' ? mensaje : undefined };
  }
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Parada marcada. El plan ya no sugiere producir ese día.' };
}

/** Quita una parada: el plan vuelve a contar ese día como de trabajo. */
export async function quitarParada(id: string, _previo?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error, count } = await supabase.from('paradas_planta').delete({ count: 'exact' }).eq('id', id);
  if (error) return { ok: false, mensaje: error.message };
  if (!count) return { ok: false, mensaje: 'No tiene permiso para quitar paradas.' };
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Parada quitada.' };
}
