'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Resuelve un registro tardío frente al conteo ya ajustado. La base revisa quién puede y no repite el movimiento. */
export async function resolverConciliacionConteo(id: string, decision: 'compensar' | 'no_incluido', exigeMotivo: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('motivo');
  const motivo = typeof v === 'string' && v.trim() ? v.trim() : null;
  if (decision === 'no_incluido' && (motivo?.length ?? 0) < 10) return { ok: false, mensaje: 'Escriba cómo se comprobó que el conteo no lo incluía.', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  if (exigeMotivo && (motivo?.length ?? 0) < 10) return { ok: false, mensaje: 'Escriba por qué se compensa: lo tardío supera el ajuste del conteo o va en sentido contrario.', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conciliacion_conteo_resolver', { p_id: id, p_decision: decision, p_motivo: motivo });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error.message) };
  for (const r of ['/produccion/silos', '/produccion/confiabilidad', '/produccion/balance', '/lotes', '/existencias']) revalidatePath(r);
  return { ok: true, mensaje: decision === 'compensar' ? 'Conciliación resuelta: el saldo queda como lo dejó el conteo.' : 'Conciliación resuelta: el registro tardío descuenta del saldo.' };
}
