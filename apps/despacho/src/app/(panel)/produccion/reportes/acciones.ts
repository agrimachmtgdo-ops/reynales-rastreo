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

const FALTA_J4 = 'Falta aplicar en Supabase la migración de J4 (20280407000100_mano_obra_j4.sql).';

/** J4 · Revisión del lunes: guarda hasta dos acuerdos de la semana (vacío = quitarlo). */
export async function guardarAcuerdosSemana(lineaId: string, semana: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const acuerdos = [1, 2].map((i) => String(f.get(`acuerdo_${i}`) ?? '').trim().slice(0, 200));
  for (const [i, a] of acuerdos.entries()) {
    if (a && a.length < 5) return { ok: false, mensaje: 'Cada acuerdo necesita al menos 5 letras.', campo: `acuerdo_${i + 1}`, errorCampo: 'Muy corto.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_acuerdos_semana', { p_linea: lineaId, p_semana: semana, p_acuerdos: acuerdos });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? FALTA_J4 : limpio(error.message) };
  revalidatePath('/produccion/reportes');
  return { ok: true, mensaje: acuerdos.some(Boolean) ? 'Acuerdos guardados.' : 'Acuerdos quitados.' };
}

/** J4 · Marca si un acuerdo de la semana anterior se cumplió. */
export async function marcarAcuerdoSemana(id: string, cumplido: boolean, _?: Resultado | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('marcar_acuerdo_semana', { p_id: id, p_cumplido: cumplido });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? FALTA_J4 : limpio(error.message) };
  revalidatePath('/produccion/reportes');
  return { ok: true, mensaje: cumplido ? 'Marcado como cumplido.' : 'Marcado como pendiente.' };
}
