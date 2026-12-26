'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerCambio } from '@/lib/origenSoya';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

const texto = (d: FormData, c: string) => String(d.get(c) ?? '').trim();
async function llamar(turnoId: string, f: string, p: Record<string, unknown>, ok: string): Promise<ResultadoFormulario> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(f, p);
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' || error.code === '42883' ? 'Esta función todavía no está habilitada. Avise al administrador.' : mensajeError(error) };
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/silos']) revalidatePath(r);
  return { ok: true, mensaje: (data as { estado?: string } | null)?.estado === 'repetido' ? 'Ya estaba registrado: no se hizo dos veces.' : ok };
}

/** Confirmar el silo al empezar, o avisar que cambió. El mismo envío (uid) no se registra dos veces. */
export async function registrarSilo(turnoId: string, uid: string, cambio: boolean, huella: string | null, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const v = { silo: texto(d, 'silo'), hora: texto(d, 'hora'), motivo: texto(d, 'motivo'), nota: texto(d, 'nota') };
  const r = leerCambio(v, cambio);
  if (!r.ok) return r;
  return llamar(turnoId, 'soya_silo_registrar', { p_turno: turnoId, p_uid: uid, p_silo: v.silo, p_hora: v.hora || null, p_motivo: cambio ? v.motivo : null, p_nota: v.nota || null, p_huella: huella },
    cambio ? 'Cambio de silo registrado.' : 'Silo confirmado.');
}
export async function corregirSilo(turnoId: string, uid: string, filaId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const quitar = texto(d, 'accion') === 'quitar', motivo = texto(d, 'motivo');
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la corrección.', campo: 'motivo' };
  return llamar(turnoId, 'soya_silo_corregir', { p_turno: turnoId, p_uid: uid, p_fila: filaId, p_silo: quitar ? null : texto(d, 'silo'), p_hora: quitar ? null : texto(d, 'hora') || null, p_motivo: motivo }, 'Corregido. Lo anterior queda en el historial.');
}
export async function pedirOtraSoya(turnoId: string, uid: string, siloId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const kg = leerKg(texto(d, 'kg')), motivo = texto(d, 'motivo');
  if (kg == null || !(kg > 0)) return { ok: false, mensaje: 'Escriba cuántos kilos como máximo.', campo: 'kg' };
  if (motivo.length < 10) return { ok: false, mensaje: 'Escriba por qué hace falta usar esa soya.', campo: 'motivo' };
  return llamar(turnoId, 'soya_excepcion_pedir', { p_turno: turnoId, p_uid: uid, p_silo: siloId, p_kg: kg, p_motivo: motivo }, 'Solicitud enviada a Gerencia.');
}
export async function decidirOtraSoya(turnoId: string, id: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const si = texto(d, 'decision') === 'si';
  if (!si && texto(d, 'decision') !== 'no') return { ok: false, mensaje: 'Indique si la autoriza.', campo: 'decision' };
  const kg = leerKg(texto(d, 'kg')), horas = Number(texto(d, 'horas'));
  if (si && (kg == null || !(kg > 0))) return { ok: false, mensaje: 'Escriba hasta cuántos kilos autoriza.', campo: 'kg' };
  return llamar(turnoId, 'soya_excepcion_decidir', { p_id: id, p_autoriza: si, p_kg: si ? kg : null, p_horas: si ? horas : null, p_nota: texto(d, 'nota') || null }, si ? 'Autorizada.' : 'Rechazada.');
}
/** Gerencia: el descuento de este turno pasa a los silos confirmados (o vuelve al de la línea). */
export async function reasignarSoya(turnoId: string, aplicar: boolean, huella: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const motivo = texto(d, 'motivo');
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo' };
  return llamar(turnoId, 'turno_origen_soya_autorizar', { p_turno: turnoId, p_aplicar: aplicar, p_motivo: motivo, p_huella: huella }, aplicar ? 'La soya se descontó de los silos confirmados.' : 'El descuento volvió al silo de la línea.');
}
