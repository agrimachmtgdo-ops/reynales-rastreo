'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { salidaDeFormulario } from '@/lib/calidadSalidas';

/** Salidas sin autorización: registro del hecho, evidencia y regularización. Las reglas y permisos viven en la base (20280820000100). */
const texto = (f: FormData, k: string) => { const v = f.get(k); return typeof v === 'string' && v.trim() ? v.trim() : null; };

async function llamar(rpc: string, args: Record<string, unknown>, ok: string | ((d: unknown) => string)): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(rpc, args);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  for (const r of ['/porteria', '/almacen', '/misiones', '/erp']) revalidatePath(r, 'layout');
  return { ok: true, mensaje: typeof ok === 'string' ? ok : ok(data) };
}

export async function registrarSalidaOcurrida(_: Resultado | null, f: FormData): Promise<Resultado> {
  const r = salidaDeFormulario((k) => texto(f, k));
  if (!r.ok) return { ...r, errorCampo: r.mensaje };
  return llamar('salida_irregular_registrar', { p: r.datos }, (d) => ((d as { repetida?: boolean } | null)?.repetida
    ? 'Esta salida ya estaba registrada: no se duplicó.' : 'Salida registrada SIN autorización. Queda pendiente de regularizar.'));
}

export async function agregarEvidencia(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('salida_irregular_evidencia', { p_id: id, p_archivo: texto(f, 'evidencia'), p_nota: texto(f, 'nota') }, 'Evidencia agregada.');
}

export async function tomarSalida(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('salida_irregular_tomar', { p_id: id, p_plazo: texto(f, 'plazo') }, 'Pendiente a su nombre.');
}

export async function cerrarSalida(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('salida_irregular_cerrar', { p_id: id, p_nota: texto(f, 'cierre'), p_documento: texto(f, 'documento'), p_referencia: texto(f, 'referencia') }, 'Salida regularizada. El registro original no cambia.');
}
