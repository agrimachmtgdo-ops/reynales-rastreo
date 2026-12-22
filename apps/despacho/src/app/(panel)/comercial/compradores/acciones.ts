'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Compradores del Perú (F1b): todo pasa por funciones mercado_* de la base, que revisan el acceso. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));
const refrescar = (ruc?: string | null) => {
  revalidatePath('/comercial/compradores');
  if (ruc) revalidatePath(`/comercial/compradores/${ruc}`);
};

/** «Crear prospecto»: crea (o reutiliza) el prospecto con el RUC y lleva a su ficha. */
export async function crearProspectoComprador(_: Resultado | null, f: FormData): Promise<Resultado> {
  const ruc = texto(f, 'ruc');
  if (!ruc) return { ok: false, mensaje: 'Falta el RUC.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('mercado_crear_prospecto', {
    p_ruc: ruc, p_subpartida: texto(f, 'subpartida') ?? '1208100000', p_oportunidad: texto(f, 'oportunidad'),
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(ruc);
  revalidatePath('/comercial/prospectos');
  redirect(`/comercial/prospectos/${data as string}`);
}

/** «Crear tarea» de una oportunidad: queda en Comercial → Mis tareas (vence mañana si no se elige). */
export async function crearTareaOportunidad(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'oportunidad');
  if (!id) return { ok: false, mensaje: 'Falta la oportunidad.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_oportunidad_tarea', { p_id: id, p_vence: null, p_responsable: null });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(texto(f, 'ruc'));
  revalidatePath('/comercial/tareas');
  return { ok: true, mensaje: 'Tarea creada en Mis tareas.' };
}

/** «No interesa»: la oportunidad deja de mostrarse. */
export async function descartarOportunidad(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'oportunidad');
  if (!id) return { ok: false, mensaje: 'Falta la oportunidad.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('mercado_oportunidad_descartar', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(texto(f, 'ruc'));
  return { ok: true, mensaje: 'Oportunidad descartada.' };
}

/** «Preparar con Claude»: pide el borrador «Cómo acercarnos» (función comprador-ia). */
export async function generarBorrador(_: Resultado | null, f: FormData): Promise<Resultado> {
  const ruc = texto(f, 'ruc');
  if (!ruc) return { ok: false, mensaje: 'Falta el RUC.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke('comprador-ia', { body: { ruc, subpartida: texto(f, 'subpartida') ?? '1208100000' } });
  if (error) {
    let detalle = '';
    try {
      const ctx = (error as { context?: Response }).context;
      if (ctx && typeof ctx.json === 'function') detalle = ((await ctx.json()) as { error?: string }).error ?? '';
    } catch { /* sin detalle */ }
    return { ok: false, mensaje: detalle || 'No se pudo preparar el borrador. Intente de nuevo en un momento.' };
  }
  const r = data as { ok?: boolean; error?: string; costo_usd?: number };
  if (!r?.ok) return { ok: false, mensaje: r?.error ?? 'No se pudo preparar el borrador.' };
  refrescar(ruc);
  return { ok: true, mensaje: `Borrador listo${r.costo_usd != null ? ` (costo US$ ${r.costo_usd.toFixed(3).replace('.', ',')})` : ''}.` };
}
