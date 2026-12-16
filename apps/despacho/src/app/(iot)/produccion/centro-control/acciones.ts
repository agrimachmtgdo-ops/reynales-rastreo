'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type ResultadoMotivo = { ok: boolean; mensaje: string };

/**
 * JEFE DE TURNO (opera la planta): pone el motivo de una parada que marcó el ESP32. Terminada, pasa sola al turno de su
 * línea; si el turno no la admite, la base deja la razón y aquí se muestra.
 */
export async function asignarMotivoParada(_: ResultadoMotivo | null, f: FormData): Promise<ResultadoMotivo> {
  const parada = String(f.get('parada_id') ?? '');
  const motivo = String(f.get('motivo_id') ?? '');
  const nota = String(f.get('nota') ?? '').trim();
  if (!UUID.test(parada)) return { ok: false, mensaje: 'Actualice la pantalla y vuelva a intentar.' };
  if (!UUID.test(motivo)) return { ok: false, mensaje: 'Elija el motivo de la parada.' };
  if (nota && (nota.length < 2 || nota.length > 300)) return { ok: false, mensaje: 'La nota va de 2 a 300 letras.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('iot_asignar_motivo_parada', { p_parada: parada, p_motivo: motivo, p_nota: nota || null });
  if (error) {
    return { ok: false, mensaje: error.code === 'P0001' || error.code === '42501' ? error.message : 'No se pudo guardar el motivo. Intente de nuevo.' };
  }
  revalidatePath('/produccion/centro-control', 'layout');
  const r = data as { en_turno?: boolean; aviso?: string | null } | null;
  if (r?.en_turno) return { ok: true, mensaje: 'Guardado. La parada ya está en el turno.' };
  if (r?.aviso) return { ok: true, mensaje: `Guardado. ${r.aviso}` };
  return { ok: true, mensaje: 'Guardado. Pasa al turno cuando la extrusora vuelva a marchar.' };
}
