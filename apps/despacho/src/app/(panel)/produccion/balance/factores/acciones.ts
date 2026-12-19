'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const FALTA = 'Falta aplicar en Supabase la migración del historial de factores (20280305000100_horas_efectivas_extrusora.sql).';
const limpio = (m: string) => mensajeError(m);

/** PRODUCCIÓN O ADMINISTRADOR: aplica o descarta (con motivo) un factor propuesto al cierre de un lote. */
export async function resolverFactor(id: string, aplicar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('motivo');
  const motivo = typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
  if (!aplicar && (!motivo || motivo.length < 5)) {
    return { ok: false, mensaje: 'Escriba por qué no se aplica el factor.', campo: 'motivo', errorCampo: 'Escriba el motivo.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aplicar_factor', { p_id: id, p_aplicar: aplicar, p_motivo: motivo });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: FALTA };
    return { ok: false, mensaje: limpio(error.message) };
  }
  revalidatePath('/produccion/balance/factores');
  revalidatePath('/produccion/turnos');
  if (!aplicar) return { ok: true, mensaje: 'Factor descartado. El valor en uso no cambia.' };
  const r = data as { valor?: number } | null;
  const val = Number(r?.valor ?? 0).toLocaleString('es-BO', { maximumFractionDigits: 2 });
  return { ok: true, mensaje: `Factor aplicado: el nuevo valor (${val}) rige para los turnos que se cierren desde ahora.` };
}
