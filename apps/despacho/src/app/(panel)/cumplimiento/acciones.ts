'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const numero = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? Number(v.trim().replace(',', '.')) : NaN;
};

/** Tolerancias y meta del cumplimiento (solo el administrador). */
export async function fijarAjustesCumplimiento(_: Resultado | null, f: FormData): Promise<Resultado> {
  const dias = numero(f, 'dias');
  const pct = numero(f, 'pct');
  const meta = numero(f, 'meta');
  const min = numero(f, 'min');
  if (!Number.isInteger(dias) || dias < 0 || dias > 10) return { ok: false, mensaje: 'Días de tolerancia: entero entre 0 y 10.', campo: 'dias', errorCampo: 'Entre 0 y 10.' };
  if (!Number.isFinite(pct) || pct < 0 || pct > 20) return { ok: false, mensaje: 'Tolerancia de toneladas: entre 0 y 20 %.', campo: 'pct', errorCampo: 'Entre 0 y 20.' };
  if (!Number.isFinite(meta) || meta < 50 || meta > 100) return { ok: false, mensaje: 'Meta de OTIF: entre 50 y 100 %.', campo: 'meta', errorCampo: 'Entre 50 y 100.' };
  if (!Number.isInteger(min) || min < 0 || min > 600) return { ok: false, mensaje: 'Tolerancia de llegada: entero entre 0 y 600 minutos.', campo: 'min', errorCampo: 'Entre 0 y 600.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_ajustes_cumplimiento', {
    p_tolerancia_dias: dias, p_tolerancia_pct: pct, p_meta_pct: meta, p_tolerancia_min: min,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Ajustes guardados.' };
}

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' ? v.trim() : '';
};

/** R2b: logística confirma o cambia la causa de un envío que no cumplió. */
export async function confirmarCausa(_: Resultado | null, f: FormData): Promise<Resultado> {
  const envio = texto(f, 'envio');
  const causa = texto(f, 'causa');
  const sugerida = texto(f, 'sugerida') || null;
  const nota = texto(f, 'nota') || null;
  const transportista = causa.startsWith('transportista_') ? texto(f, 'transportista') || null : null;
  if (!causa) return { ok: false, mensaje: 'Elija la causa.', campo: 'causa', errorCampo: 'Elija una causa.' };
  if (causa.startsWith('transportista_') && !transportista)
    return { ok: false, mensaje: 'Elija el transportista responsable.', campo: 'transportista', errorCampo: 'Elija el transportista.' };
  if (sugerida && sugerida !== causa && (!nota || nota.length < 5))
    return { ok: false, mensaje: 'Escriba una nota: la causa elegida no es la sugerida.', campo: 'nota', errorCampo: 'Explique el cambio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_causa_falla', {
    p_envio: envio, p_causa: causa, p_transportista: transportista, p_nota: nota, p_sugerida: sugerida,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Causa guardada.' };
}

/** R2b: gerencia valida o rechaza que una falla ajena salga del OTIF controlable. */
export async function validarExclusion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const validar = texto(f, 'decision') === 'validar';
  const nota = texto(f, 'nota') || null;
  if (!validar && (!nota || nota.length < 5))
    return { ok: false, mensaje: 'Escriba por qué la falla es propia.', campo: 'nota', errorCampo: 'Explique el rechazo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('validar_exclusion', { p_envio: texto(f, 'envio'), p_validar: validar, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: validar ? 'Exclusión validada.' : 'Exclusión rechazada: la falla queda como propia.' };
}

/** R2b: gerencia reabre una exclusión validada o rechazada, con motivo. */
export async function reabrirExclusion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo para reabrirla.', campo: 'motivo', errorCampo: 'Escriba el motivo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_exclusion', { p_envio: texto(f, 'envio'), p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Exclusión reabierta.' };
}
