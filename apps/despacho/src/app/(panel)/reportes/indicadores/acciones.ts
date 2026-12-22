'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const numero = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? Number(v.trim().replace(',', '.')) : NaN;
};

const CAMPOS = [
  { campo: 'otif', nombre: 'OTIF' },
  { campo: 'puntualidad', nombre: 'Puntualidad' },
  { campo: 'expedientes', nombre: 'Expedientes completos' },
  { campo: 'senal', nombre: 'Señal GPS' },
] as const;

/** Metas del Centro de reportes (solo el administrador). */
export async function fijarMetas(_: Resultado | null, f: FormData): Promise<Resultado> {
  const v: Record<string, number> = {};
  for (const c of CAMPOS) {
    const n = numero(f, c.campo);
    if (!Number.isFinite(n) || n < 50 || n > 100) {
      return { ok: false, mensaje: `Meta de ${c.nombre}: entre 50 y 100 %.`, campo: c.campo, errorCampo: 'Entre 50 y 100.' };
    }
    v[c.campo] = n;
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_metas_reportes', {
    p_otif: v.otif, p_puntualidad: v.puntualidad, p_expedientes: v.expedientes, p_senal: v.senal,
  });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath('/reportes', 'layout');
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Metas guardadas.' };
}

const CAMPOS_PILOTO = [
  { campo: 'viajes', nombre: 'Viajes por el sistema' },
  { campo: 'gps', nombre: 'GPS útil' },
  { campo: 'ticket', nombre: 'Ticket de balanza' },
  { campo: 'prueba', nombre: 'Prueba de entrega' },
  { campo: 'documentos', nombre: 'Documentos al salir' },
] as const;

/** Metas del tablero de adopción del piloto (solo el administrador). */
export async function fijarMetasAdopcion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const v: Record<string, number> = {};
  for (const c of CAMPOS_PILOTO) {
    const n = numero(f, c.campo);
    if (!Number.isFinite(n) || n < 50 || n > 100) {
      return { ok: false, mensaje: `Meta de ${c.nombre}: entre 50 y 100 %.`, campo: c.campo, errorCampo: 'Entre 50 y 100.' };
    }
    v[c.campo] = n;
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_metas_adopcion', {
    p_viajes: v.viajes, p_gps: v.gps, p_ticket: v.ticket, p_prueba: v.prueba, p_documentos: v.documentos,
  });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath('/reportes', 'layout');
  return { ok: true, mensaje: 'Metas del piloto guardadas.' };
}

/** RR1 · Metas de los reportes de recepciones (solo el administrador). */
export async function fijarMetasRecepcion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const grado = numero(f, 'grado');
  const rechazos = numero(f, 'rechazos');
  const condicion = numero(f, 'condicion');
  const planta = numero(f, 'planta');
  if (!Number.isFinite(grado) || grado < 50 || grado > 100) return { ok: false, mensaje: 'Grado promedio: entre 50 y 100.', campo: 'grado', errorCampo: 'Entre 50 y 100.' };
  if (!Number.isFinite(rechazos) || rechazos < 0 || rechazos > 100) return { ok: false, mensaje: 'Rechazos: entre 0 y 100 %.', campo: 'rechazos', errorCampo: 'Entre 0 y 100.' };
  if (!Number.isFinite(condicion) || condicion < 0 || condicion > 100) return { ok: false, mensaje: 'Aceptados con condición: entre 0 y 100 %.', campo: 'condicion', errorCampo: 'Entre 0 y 100.' };
  if (!Number.isFinite(planta) || planta < 5 || planta > 1440) return { ok: false, mensaje: 'Tiempo en planta: entre 5 y 1.440 minutos.', campo: 'planta', errorCampo: 'Entre 5 y 1.440.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_metas_recepcion', { p_grado: grado, p_rechazos: rechazos, p_condicion: condicion, p_planta_min: planta });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath('/reportes', 'layout');
  return { ok: true, mensaje: 'Metas de recepción guardadas.' };
}
