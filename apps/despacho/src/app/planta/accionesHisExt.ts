'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { leerKg } from '@/lib/pesos';
import type { ResultadoFormulario } from '@/componentes/errorCampo';
import { METODOS_HIS } from '@/lib/hisExt';

function refrescar(turnoId: string) {
  for (const r of [`/planta/${turnoId}`, `/planta/${turnoId}/cerrar`, `/produccion/turnos/${turnoId}`, '/produccion/silos']) revalidatePath(r);
}
const texto = (d: FormData, c: string) => String(d.get(c) ?? '').trim();
const fallo = (e: { code?: string; message: string }): ResultadoFormulario => ({
  ok: false, mensaje: e.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador.' : mensajeError(e),
});

/** Registra el HIS-EXT que entró de verdad: sale una sola vez de su silo. El mismo envío no descuenta dos veces. */
export async function registrarHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const kg = leerKg(texto(d, 'kg'));
  if (kg == null || !Number.isFinite(kg) || kg <= 0) return { ok: false, mensaje: 'Escriba los kilos usados, solo con números: por ejemplo 2.700.', campo: 'kg' };
  const metodo = texto(d, 'metodo');
  if (!METODOS_HIS.some((m) => m.id === metodo)) return { ok: false, mensaje: 'Elija cómo se conoce la cantidad.', campo: 'metodo' };
  const nota = texto(d, 'nota');
  if (metodo !== 'pesado' && nota.length < 3) return { ok: false, mensaje: 'Escriba de dónde sale la cantidad, por ejemplo «3 big bags de 900 kg».', campo: 'nota' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_his_ext_turno', { p_turno: turnoId, p_uid: texto(d, 'uid'), p_kg: kg, p_metodo: metodo, p_nota: nota || null, p_es_total: d.get('es_total') === '1' });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: (data as { estado?: string } | null)?.estado === 'repetido' ? 'Ya estaba registrado: no se descontó otra vez.' : `${kg.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg de HIS-EXT registrados.` };
}

/** Constancia de que lo registrado es todo, o de que no se usó (con la forma en que se comprobó). */
export async function confirmarHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_his_ext_turno', { p_turno: turnoId, p_nota: texto(d, 'nota') || null });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Constancia guardada. El resto de la materia prima se asienta como soya.' };
}

export async function anularConstanciaHisExt(turnoId: string, _: ResultadoFormulario | null, d: FormData): Promise<ResultadoFormulario> {
  const motivo = texto(d, 'motivo');
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la corrección.', campo: 'motivo' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_confirmacion_his_ext', { p_turno: turnoId, p_motivo: motivo });
  if (error) return fallo(error);
  refrescar(turnoId);
  return { ok: true, mensaje: 'Constancia anulada. HIS-EXT vuelve a quedar por declarar.' };
}
