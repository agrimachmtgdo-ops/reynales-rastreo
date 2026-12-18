'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const FALTA = 'Falta aplicar en Supabase la migración de P4 de Producción (20271229000100_produccion_p4.sql).';
const limpio = (m: string) => mensajeError(m);

/** P4 · Conciliación: motivo de la diferencia de harina de un turno (vacío = quitarlo). */
export async function guardarMotivoConciliacion(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  const nota = String(f.get('nota') ?? '').trim();
  if (motivo === 'otro' && nota.length < 5) return { ok: false, mensaje: 'Con «Otro» escriba la nota.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_conciliacion_turno', { p_turno: turnoId, p_motivo: motivo || null, p_nota: nota || null });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? FALTA : limpio(error.message) };
  revalidatePath('/produccion/reportes');
  return { ok: true, mensaje: motivo ? 'Motivo guardado.' : 'Motivo quitado.' };
}
