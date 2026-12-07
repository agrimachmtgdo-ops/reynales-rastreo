'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

const fechaValida = (f: string) => /^\d{4}-\d{2}-\d{2}$/.test(f);

/** Producción aprueba el día: guarda las tres novedades y la copia de las cifras; aprueba los turnos cerrados. */
export async function aprobarParte(fecha: string, metas: Record<string, number | null>, _: Resultado | null, f: FormData): Promise<Resultado> {
  if (!fechaValida(fecha)) return { ok: false, mensaje: 'Fecha no válida.' };
  const novedades = [1, 2, 3].map((i) => String(f.get(`novedad${i}`) ?? '').trim().slice(0, 300));
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('aprobar_parte_diario', { p_fecha: fecha, p_novedades: novedades, p_metas: metas });
  if (error) return { ok: false, mensaje: error.code === 'P0001' || error.code === '42501' ? error.message : 'No se pudo aprobar. Vuelva a intentar.' };
  revalidatePath('/produccion/parte');
  revalidatePath('/produccion/turnos');
  const n = Number((data as { turnos_aprobados?: number } | null)?.turnos_aprobados ?? 0);
  return { ok: true, mensaje: `Parte aprobado${n ? ` y ${n} turno${n === 1 ? '' : 's'} aprobado${n === 1 ? '' : 's'}` : ''}.` };
}

/** ADMINISTRADOR: reabre un parte aprobado, con motivo. La copia anterior queda en el historial. */
export async function reabrirParte(fecha: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se reabre el parte.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_parte_diario', { p_fecha: fecha, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: error.code === 'P0001' || error.code === '42501' ? error.message : 'No se pudo reabrir.' };
  revalidatePath('/produccion/parte');
  return { ok: true, mensaje: 'Parte reabierto. Corrija y vuelva a aprobar.' };
}
