'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
import { leerSoya } from '@/lib/soyaTurno';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

/** Indica de qué silo salió la soya del turno: toda la calculada o una parte pesada. */
export async function declararSoya(turnoId: string, uid: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const texto = (c: string) => String(d.get(c) ?? '').trim();
  const r = leerSoya(texto('alcance'), texto('silo'), leerKg(texto('kg')), texto('nota'));
  if (!r.ok) return r;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('turno_soya_declarar', { p_turno: turnoId, p_uid: uid, p_silo: texto('silo'), p_kg: r.kg, p_nota: texto('nota') });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador.' : mensajeError(error) };
  for (const p of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/silos']) revalidatePath(p);
  return { ok: true, mensaje: 'Registrado. La soya de este turno sale del silo indicado.' };
}
