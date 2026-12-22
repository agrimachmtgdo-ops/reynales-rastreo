'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';

/** Reglas del centro de alarmas (E2): nivel, plazo y encendido de cada tipo; hora del resumen. */
export type ResultadoRegla = { ok: boolean; mensaje: string };
const NIVELES = ['urgente', 'decidir', 'escalada', 'resumen'];

const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));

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
  const { error: errorRefrescar } = await supabase.rpc('alarmas_refrescar');
  // No bloquea: lo principal ya se guardó y la revisión de cada minuto vuelve a aplicarlo.
  if (errorRefrescar) console.error(`No se refrescaron las alarmas al momento: ${mensajeError(errorRefrescar)}`);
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

/** E3: horario de silencio (de noche solo avisan las urgentes). */
export async function guardarSilencio(desde: string, hasta: string): Promise<ResultadoRegla> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_alarmas_silencio', { p_desde: desde, p_hasta: hasta });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/catalogos/alarmas');
  revalidatePath('/pendientes');
  return { ok: true, mensaje: desde === hasta ? 'Silencio apagado: todo avisa a cualquier hora.' : `De ${desde} a ${hasta} solo avisan las urgentes.` };
}

/** E3: meta de «resueltas a tiempo» del reporte Tiempo de respuesta. */
export async function guardarMetaATiempo(pct: number): Promise<ResultadoRegla> {
  if (!Number.isInteger(pct) || pct < 50 || pct > 100) return { ok: false, mensaje: 'La meta va de 50 a 100 %.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_alarmas_meta', { p_pct: pct });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/catalogos/alarmas');
  revalidatePath('/reportes/alarmas');
  return { ok: true, mensaje: `Meta guardada: ${pct} % resueltas a tiempo.` };
}
