'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const FALTA = 'Falta aplicar en Supabase la migración de la fase 1 de producción (20280210000100_produccion_f1_medicion.sql).';
const limpio = (m: string) => mensajeError(m);

/** ADMINISTRADOR: enciende o apaga un control de la revisión de producción, con motivo (queda en el historial). */
export async function fijarControl(clave: string, activo: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_control_produccion', { p_clave: clave, p_activo: activo, p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: error.code === 'PGRST202' ? FALTA : limpio(error.message) };
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: activo ? 'Control encendido.' : 'Control apagado.' };
}

/** ADMINISTRADOR (fase 2): cambia el umbral de un control (horas, %, minutos), con motivo. */
export async function fijarValorControl(clave: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  const valor = Number(String(f.get('valor') ?? '').replace(',', '.'));
  if (!Number.isFinite(valor) || valor < 0) return { ok: false, mensaje: 'Escriba un número.', campo: 'valor', errorCampo: 'Número de 0 en adelante.' };
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_valor_control_produccion', { p_clave: clave, p_valor: valor, p_motivo: motivo.slice(0, 300) });
  if (error) {
    return { ok: false, mensaje: error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de la fase 2 de producción (20280211000100_produccion_f2_controles.sql).' : limpio(error.message) };
  }
  revalidatePath('/produccion/controles');
  return { ok: true, mensaje: 'Umbral cambiado.' };
}
