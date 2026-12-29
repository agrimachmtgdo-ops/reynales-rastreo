'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

function refrescar(turnoId: string) {
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/por-aprobar', '/produccion/silos']) revalidatePath(r);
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

/** Pide entregar sin la cantidad. No autoriza nada: eso lo hace otra persona con su cuenta. */
export async function pedirExcepcionHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const datos = { responsable: texto(d, 'responsable'), causa: texto(d, 'causa'), plazo: texto(d, 'plazo') };
  if (datos.causa.length < 20) return { ok: false, mensaje: 'Escriba por qué no se conoce la cantidad (al menos 20 letras).', campo: 'causa' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_excepcion_solicitar', { p_turno: turnoId, p_id: texto(d, 'uid'), p_datos: datos });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Solicitud enviada. Podrá entregar cuando la autorice otra persona de Producción o Gerencia.' };
}

/** Autoriza o rechaza una excepción con la cuenta de quien está en sesión. */
export async function resolverExcepcionHisExt(turnoId: string, solicitud: string, autoriza: boolean, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const nota = texto(d, 'nota');
  if (!autoriza && nota.length < 5) return { ok: false, mensaje: 'Escriba por qué no la autoriza.', campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_excepcion_resolver', { p_turno: turnoId, p_id: texto(d, 'uid'), p_solicitud: solicitud, p_autoriza: autoriza, p_nota: nota || null });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: autoriza ? 'Excepción autorizada con su nombre. El turno no se aprueba hasta declarar el HIS-EXT.' : 'Excepción rechazada.' };
}

/** Dictamen de Calidad sobre un lote de HIS-EXT. No mueve kilos. */
export async function dictaminarHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const nota = texto(d, 'nota'), decision = texto(d, 'decision');
  if (nota.length < 10) return { ok: false, mensaje: 'Escriba en qué se basa el dictamen (al menos 10 letras).', campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_dictaminar', { p_lote: texto(d, 'lote'), p_id: texto(d, 'uid'), p_decision: decision, p_nota: nota });
  if (error) return fallo(error);
  refrescar(turnoId);
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: decision === 'apto' ? 'Dictamen guardado: el lote es apto.' : 'Dictamen guardado: el lote queda retenido.' };
}

/** Incidencia de HIS-EXT, también de un turno aprobado. Queda escrita y no mueve existencias. */
export async function incidenciaHisExt(turnoId: string, declara: boolean, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const kg = texto(d, 'kg') ? leerKg(texto(d, 'kg')) : null, nota = texto(d, 'nota');
  if (texto(d, 'kg') && (kg == null || !(kg > 0))) return { ok: false, mensaje: 'Los kilos están mal escritos. Si no se conocen, déjelo vacío.', campo: 'kg' };
  if (nota.length < 20) return { ok: false, mensaje: 'Describa lo que ocurrió (al menos 20 letras).', campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_incidencia_registrar', { p_turno: turnoId, p_id: texto(d, 'uid'), p_datos: { tipo: texto(d, 'tipo'), lote: texto(d, 'lote'), kg, nota, responsable: texto(d, 'responsable'), declara } });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: declara ? 'Queda declarado con la incidencia. No se descontó ningún kilo; quien apruebe escribirá su motivo.' : 'Incidencia anotada. No cambió existencias, el lote ni la aprobación.' };
}

/** Respaldo de un ingreso guardado después del cierre. Lo da otra persona de Producción o Gerencia; no mueve kilos. */
export async function respaldarHisExt(turnoId: string, movimiento: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const datos = { movimiento, hora: texto(d, 'hora'), kg: leerKg(texto(d, 'kg')), documento: texto(d, 'documento'), motivo: texto(d, 'motivo') };
  if (!datos.hora) return { ok: false, mensaje: 'Escriba el día y la hora en que entró al silo.', campo: 'hora' };
  if (datos.kg == null || !(datos.kg > 0)) return { ok: false, mensaje: 'Escriba los kilos que respalda.', campo: 'kg' };
  if (datos.documento.length < 5) return { ok: false, mensaje: 'Escriba el documento o la evidencia (al menos 5 letras).', campo: 'documento' };
  if (datos.motivo.length < 10) return { ok: false, mensaje: 'Escriba por qué se guardó después (al menos 10 letras).', campo: 'motivo' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_respaldo_registrar', { p_turno: turnoId, p_id: texto(d, 'uid'), p_datos: datos });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Respaldo registrado con su nombre. La declaración la hace otra persona.' };
}

export async function anularRespaldoHisExt(turnoId: string, respaldo: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const motivo = texto(d, 'motivo');
  if (motivo.length < 10) return { ok: false, mensaje: 'Escriba por qué se anula (al menos 10 letras).', campo: 'motivo' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('his_ext_respaldo_anular', { p_id: respaldo, p_motivo: motivo });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Respaldo anulado. Queda a la vista con su motivo.' };
}
