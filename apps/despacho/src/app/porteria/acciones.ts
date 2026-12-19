'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

function refrescar() {
  revalidatePath('/porteria');
  revalidatePath('/almacen', 'layout');
  revalidatePath('/misiones', 'layout');
}

/** Entrada del camión a planta (la misma llegada que marcan logística, almacén y producción). */
export async function marcarEntrada(asignacionId: string, _: Resultado | null, _f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_llegada', { p_asignacion: asignacionId, p_momento: new Date().toISOString() });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  return { ok: true, mensaje: 'Entrada registrada.' };
}

/** Salida por la puerta. Sin carga cerrada pide motivo, se registra igual y avisa a gerencia. */
export async function marcarSalida(asignacionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim() || null;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('porteria_marcar_salida', { p_asignacion: asignacionId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  return data === false
    ? { ok: true, mensaje: 'Salida registrada SIN autorización. Se avisó a gerencia, logística y almacén.' }
    : { ok: true, mensaje: 'Salida registrada.' };
}

/** Salida de una nota de venta local cargada (VL4): placa y conductor de quien retira. */
export async function salidaVentaLocal(notaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('vl_salida', {
    p_nota: notaId, p_placa: String(f.get('placa') ?? '').trim() || null, p_conductor: String(f.get('conductor') ?? '').trim() || null,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar();
  revalidatePath('/erp', 'layout');
  return { ok: true, mensaje: 'Salida de la venta local registrada.' };
}
