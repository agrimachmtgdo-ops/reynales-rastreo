'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: arranque, parada final o «No trabajó» de una extrusora. Corregir agrega un registro con motivo. */
export async function registrarExtrusora(turnoId: string, equipoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const dato = (c: string) => String(f.get(c) ?? '').trim();
  const accion = dato('accion'), hora = dato('hora'), motivo = dato('motivo');
  if (accion !== 'sin_trabajo' && !/^([01]\d|2[0-3]):[0-5]\d$/.test(hora)) return { ok: false, mensaje: 'Escriba la hora real, por ejemplo 08:40.', campo: 'hora', errorCampo: 'Hora HH:MM.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('turno_extrusora_registrar', { p_turno: turnoId, p_datos: { uid: dato('uid'), equipo_id: equipoId, accion, hora: hora || null, motivo: motivo || null } });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/planta/${turnoId}`, 'layout');
  revalidatePath('/calidad', 'layout');
  return { ok: true, mensaje: accion === 'arranque' ? 'Arranque anotado.' : accion === 'parada' ? 'Parada final anotada.' : 'Queda anotado que no trabajó.' };
}
