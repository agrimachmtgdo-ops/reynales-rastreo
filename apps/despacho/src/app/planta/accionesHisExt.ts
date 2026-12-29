'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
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

/** Entrega sin la cantidad, con responsable y plazo. Deja cerrar el turno; no registra kilos ni levanta el bloqueo de la aprobación. */
export async function excepcionHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const datos = { responsable: texto(d, 'responsable'), autoriza: texto(d, 'autoriza'), causa: texto(d, 'causa'), plazo: texto(d, 'plazo') };
  if (datos.causa.length < 20) return { ok: false, mensaje: 'Escriba por qué no se conoce la cantidad (al menos 20 letras).', campo: 'causa' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_excepcion_entrega', { p_turno: turnoId, p_id: texto(d, 'uid'), p_datos: datos });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Excepción guardada. Puede entregar el turno; no se aprueba hasta declarar el HIS-EXT.' };
}

/** Incidencia de HIS-EXT, también de un turno aprobado. Queda escrita y no mueve existencias. */
export async function incidenciaHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const kg = texto(d, 'kg') ? leerKg(texto(d, 'kg')) : null, nota = texto(d, 'nota');
  if (texto(d, 'kg') && (kg == null || !(kg > 0))) return { ok: false, mensaje: 'Los kilos están mal escritos. Si no se conocen, déjelo vacío.', campo: 'kg' };
  if (nota.length < 20) return { ok: false, mensaje: 'Describa lo que ocurrió (al menos 20 letras).', campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_incidencia_registrar', { p_turno: turnoId, p_id: texto(d, 'uid'), p_datos: { tipo: texto(d, 'tipo'), lote: texto(d, 'lote'), kg, nota, responsable: texto(d, 'responsable') } });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Incidencia anotada. No cambió existencias, el lote ni la aprobación.' };
}
