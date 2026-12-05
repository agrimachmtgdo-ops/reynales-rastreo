'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';

/** Reglas del centro de alarmas (E2): nivel, plazo y encendido de cada tipo; hora del resumen. */
export type ResultadoRegla = { ok: boolean; mensaje: string };
const NIVELES = ['urgente', 'decidir', 'escalada', 'resumen'];

const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Falta aplicar en Supabase la migración del centro de alarmas E2 (20270521000100_centro_alarmas_e2).'
  : m);

export async function guardarRegla(tipo: string, nivel: string, plazo: string, activa: boolean): Promise<ResultadoRegla> {
  if (!NIVELES.includes(nivel)) return { ok: false, mensaje: 'Elija un nivel.' };
  const p = plazo.trim() === '' ? null : Number(plazo);
  if (p !== null && (!Number.isInteger(p) || p < 5 || p > 10080)) {
    return { ok: false, mensaje: 'El plazo va de 5 a 10.080 minutos (vacío = no escala).' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_alarma_tipo', { p_tipo: tipo, p_nivel: nivel, p_plazo_min: p, p_activa: activa });
  if (error) return { ok: false, mensaje: amable(error.message) };
  // Aplica al momento a las alarmas vivas (además de la revisión de cada minuto).
  await supabase.rpc('alarmas_refrescar');
  revalidatePath('/catalogos/alarmas');
  revalidatePath('/pendientes');
  return { ok: true, mensaje: activa ? 'Guardado.' : 'Guardado: este tipo queda apagado y sus alarmas se cierran.' };
}

export async function guardarHoraResumen(hora: string): Promise<ResultadoRegla> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_alarmas_resumen_hora', { p_hora: hora });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/catalogos/alarmas');
  return { ok: true, mensaje: `El resumen saldrá cada día a las ${hora} (desde mañana si hoy ya salió).` };
}
