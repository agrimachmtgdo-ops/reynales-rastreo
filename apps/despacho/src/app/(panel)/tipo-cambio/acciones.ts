'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerTc } from '@/lib/tipoCambio';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

function refrescar() {
  revalidatePath('/tipo-cambio');
  revalidatePath('/precios');
  revalidatePath('/reportes', 'layout');
}

/** Carga o corrige el tipo de cambio de un día (solo el administrador; el motivo es obligatorio). */
export async function guardarTipoCambio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = f.get('fecha');
  if (typeof fecha !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(fecha)) {
    return { ok: false, mensaje: 'Elija el día.', campo: 'fecha', errorCampo: 'Falta el día.' };
  }
  const valor = leerTc(f.get('valor'));
  if (valor === null) {
    return { ok: false, mensaje: 'Escriba los bolivianos por dólar, por ejemplo 12,07.', campo: 'valor', errorCampo: 'Entre 1 y 50.' };
  }
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 3) {
    return { ok: false, mensaje: 'Anote el motivo de la carga o corrección.', campo: 'motivo', errorCampo: 'Falta el motivo.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tipo_cambio_dia', { p_fecha: fecha, p_valor: valor, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  return { ok: true, mensaje: 'Guardado. Este valor manda: la lectura del BCB ya no lo cambia.' };
}

/** Acepta un valor del BCB que quedó en revisión por un salto grande. */
export async function aceptarRevision(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = f.get('fecha');
  if (typeof fecha !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, mensaje: 'Falta el día.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_tipo_cambio_revision', { p_fecha: fecha });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  return { ok: true, mensaje: 'Aceptado: el valor del BCB ya se usa.' };
}

/** Lee ahora la web del BCB (la misma función que corre sola a las 19:00, 22:00 y 07:00). */
export async function leerAhora(_: Resultado | null, _f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{
    ok: boolean; error?: string; valor?: number; nuevos?: number; actualizados?: number; revision?: number;
  }>('tipo-cambio-bcb', { body: {} });
  refrescar();
  if (error || !data?.ok) {
    let texto = data?.error ?? '';
    // Con un error HTTP, el cuerpo trae el motivo.
    const ctx = (error as { context?: Response } | null)?.context;
    if (!texto && ctx && typeof ctx.json === 'function') {
      try { texto = ((await ctx.json()) as { error?: string }).error ?? ''; } catch { /* sin cuerpo */ }
    }
    return { ok: false, mensaje: `No se pudo leer el BCB: ${texto || (error ? mensajeError(error, 'sin respuesta') : 'sin respuesta')}` };
  }
  const partes = [`${data.nuevos ?? 0} días nuevos`];
  if (data.actualizados) partes.push(`${data.actualizados} corregidos`);
  if (data.revision) partes.push(`${data.revision} en revisión`);
  return { ok: true, mensaje: `Lectura correcta: Bs ${data.valor?.toLocaleString('es-BO')} · ${partes.join(' · ')}.` };
}
