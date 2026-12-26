import type { crearClienteServidor } from '@/lib/supabase/server';
import { silosDeConsumo, type ControlesOp, type DesempenoOp, type Mezcla, type MovimientosOp, type TurnoOp } from '@/lib/operacionTurno';
import { motivoDeLinea } from '@/lib/turnoPlanta';
import type { SiloConsumo } from '../RegistrarEvento';
import type { MotivoOp } from './Maquinas';
import type { DatosOperacion } from './OperacionTurno';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
/** Todo lo de la operación de un turno. null: el control está apagado o la migración no está: la pantalla sigue como antes. */
export async function cargarOperacion(supabase: Cliente, turnoId: string, lineaId: string): Promise<DatosOperacion | null> {
  const { data: v, error } = await supabase.rpc('op_turno_ver', { p_turno: turnoId });
  const d = v as TurnoOp | { activo: false } | null;
  if (error || !d?.activo) return null;
  const [{ data: m }, { data: c }, { data: mv }, { data: mo }, { data: je }, { data: s }, { data: li }, { data: de }] = await Promise.all([
    supabase.rpc('op_turno_mezcla', { p_turno: turnoId }),
    supabase.rpc('op_turno_controles', { p_turno: turnoId }),
    supabase.rpc('op_turno_movimientos', { p_turno: turnoId }),
    supabase.from('motivos_planta').select('id, nombre, parada_tipo, lineas').eq('tipo', 'parada').eq('activo', true).order('orden').order('nombre'),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
    d.puede ? supabase.rpc('silos_para_consumo') : Promise.resolve({ data: [] }),
    supabase.from('lineas_planta').select('silos_aditivos').eq('id', lineaId).maybeSingle(),
    supabase.rpc('op_turno_desempeno', { p_turno: turnoId }),
  ]);
  const mezcla = m as Mezcla | { activo: false } | null, controles = c as ControlesOp | null;
  return {
    d, mezcla: mezcla?.activo ? mezcla : null, movimientos: (mv as MovimientosOp | null) ?? null,
    controles: controles?.activo ? controles : { activo: true, impide_cierre: false, impide_aprobacion: false, puede_justificar: false, puede_descartar: false, items: [], colas: [] },
    motivos: ((mo ?? []) as (MotivoOp & { lineas?: string[] | null })[]).filter((x) => motivoDeLinea(x, lineaId)).map(({ id, nombre, parada_tipo }) => ({ id, nombre, parada_tipo })),
    jefes: (je ?? []) as { id: string; nombre: string }[],
    desempeno: (de as DesempenoOp | null)?.activo ? de as DesempenoOp : null,
    // Los saldos no hacen falta para registrar: no salen del servidor.
    silos: silosDeConsumo((s ?? []) as SiloConsumo[], 'aditivo', li as { silos_aditivos?: string[] | null } | null, new Set()).map((x) => ({ ...x, lotes: x.lotes.map((l) => ({ ...l, saldo_kg: 0 })) })),
  };
}
