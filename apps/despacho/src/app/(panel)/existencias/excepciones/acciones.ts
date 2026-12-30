'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';
import { horaDeCampo, pasaDelPlazo } from '@/lib/calidadSalidas';

/** Excepción de Gerencia por viaje (o venta local) y lote. Las reglas y permisos viven en la base (20280820000100 y 20280825000100). */
const texto = (f: FormData, k: string) => { const v = f.get(k); return typeof v === 'string' && v.trim() ? v.trim() : null; };

async function llamar(rpc: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(rpc, args);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  for (const r of ['/existencias', '/almacen', '/misiones', '/erp', '/porteria']) revalidatePath(r, 'layout');
  return { ok: true, mensaje: ok };
}

export async function pedirExcepcion(destino: { asignacion: string } | { nota: string }, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('calidad_excepcion_pedir', { p_asignacion: 'asignacion' in destino ? destino.asignacion : null, p_nota: 'nota' in destino ? destino.nota : null, p_lote: texto(f, 'lote'), p_motivo: texto(f, 'motivo') },
    'Solicitud enviada a Gerencia. Hasta que la otorgue, el lote sigue sin poder salir con autorización.');
}

export async function otorgarExcepcion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const vence = horaDeCampo(texto(f, 'vence_en'));
  if (!vence) return { ok: false, mensaje: 'Escriba hasta cuándo vale.', campo: 'vence_en' };
  if (pasaDelPlazo(vence)) return { ok: false, mensaje: 'La excepción vale 24 horas como máximo.', campo: 'vence_en' };
  return llamar('calidad_excepcion_decidir', { p_id: id, p_otorga: true, p: { motivo: texto(f, 'motivo'), condiciones: texto(f, 'condiciones'), referencia: texto(f, 'referencia'), evidencia: texto(f, 'evidencia'), vence_en: vence } },
    'Excepción otorgada para este viaje y este lote. El estado del lote no cambió.');
}

export async function rechazarExcepcion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('calidad_excepcion_decidir', { p_id: id, p_otorga: false, p: { motivo: texto(f, 'motivo') } }, 'Solicitud rechazada.');
}

export async function anularExcepcion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return llamar('calidad_excepcion_anular', { p_id: id, p_motivo: texto(f, 'motivo') }, 'Excepción anulada. Queda en el historial.');
}
