'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

function refrescar(turnoId: string) {
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/silos']) revalidatePath(r);
}
const texto = (d: FormData, c: string) => String(d.get(c) ?? '').trim();
const fallo = (e: { code?: string; message: string }): ResultadoFormulario => ({
  ok: false, mensaje: e.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador.' : mensajeError(e),
});

export async function anularConstanciaHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const motivo = texto(d, 'motivo');
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la corrección.', campo: 'motivo' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_confirmacion_his_ext', { p_turno: turnoId, p_motivo: motivo });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Constancia anulada. HIS-EXT vuelve a quedar por declarar.' };
}
