import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { EstadoProceso, TurnoProceso } from '@/lib/calidadOperativa';
import type { MarchaTurno } from '@/lib/extrusorasTurno';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Extrusoras del turno con su arranque y parada. Sin extrusoras (o si la base aún no tiene el registro) no hay sección. */
export async function cargarExtrusoras(supabase: Cliente, turno: string): Promise<MarchaTurno | null> {
  const { data } = await supabase.rpc('turno_extrusoras_ver', { p_turno: turno });
  const m = data as MarchaTurno | null;
  return m?.equipos?.length ? m : null;
}

/** El turno, si la persona tiene el permiso exclusivo de rojo fenol y rige ahora. Lo decide la base. */
export async function rojoFenolDelTurno(supabase: Cliente, turno: string): Promise<{ turno: TurnoProceso; tolerancia: number | null } | null> {
  const { data } = await supabase.rpc('calidad_proceso_estado');
  const e = data as EstadoProceso | null;
  const t = e?.turnos?.find((x) => x.id === turno && x.registra_rojo && x.equipos.length > 0);
  return t ? { turno: t, tolerancia: e!.tolerancia } : null;
}
