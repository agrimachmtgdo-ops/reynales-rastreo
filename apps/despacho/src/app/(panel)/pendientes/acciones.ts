'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { autorizarCotizacion } from '@/app/(panel)/pedidos/cotizaciones/acciones';
import { responderPropuesta } from '@/app/(panel)/precios/acciones';
import { mensajeError } from '@/lib/errores';

/** Centro de alarmas (E1–E2): tomar, posponer, marcar vista y la acción directa de «Por decidir». */
export type ResultadoAlarma = { ok: boolean; mensaje: string };

const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));

function refrescar() {
  revalidatePath('/pendientes');
}

export async function tomarAlarma(id: string): Promise<ResultadoAlarma> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alarma_tomar', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Quedó a su nombre: el resto del equipo ve que usted la atiende.' };
}

export async function posponerAlarma(id: string, horas: number): Promise<ResultadoAlarma> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alarma_posponer', { p_id: id, p_horas: horas });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: `Pospuesta ${horas} ${horas === 1 ? 'hora' : 'horas'}: vuelve sola a la lista.` };
}

export async function resolverAlarma(id: string): Promise<ResultadoAlarma> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alarma_resolver', { p_id: id, p_nota: null });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Marcada como vista.' };
}

/** Fuera de oficina: mientras esté activo, el administrador recibe los avisos de «Por decidir» y «Escaladas». */
export async function fijarFueraOficina(activo: boolean, hasta: string | null): Promise<ResultadoAlarma> {
  if (hasta && !/^\d{4}-\d{2}-\d{2}$/.test(hasta)) return { ok: false, mensaje: 'Elija una fecha válida.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_fuera_oficina', { p_activo: activo, p_hasta: activo ? hasta || null : null });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return {
    ok: true,
    mensaje: activo ? 'Listo: el administrador recibe sus avisos mientras usted está fuera.' : 'Bienvenido: los avisos vuelven a sonarle a usted.',
  };
}

/** Autorizar la cotización o aprobar la propuesta de precio sin salir de «Pendientes». Devolver se hace en su pantalla, con el motivo. */
export async function accionDirecta(id: string): Promise<ResultadoAlarma> {
  const supabase = await crearClienteServidor();
  const { data: a, error } = await supabase.from('alarmas').select('tipo, ref_id, estado').eq('id', id).maybeSingle();
  if (error) return { ok: false, mensaje: amable(error.message) };
  if (!a || a.estado === 'resuelta') return { ok: false, mensaje: 'Esta alarma ya se resolvió.' };
  let r: { ok: boolean; mensaje: string };
  if (a.tipo === 'cotizacion_bajo_piso') r = await autorizarCotizacion(a.ref_id, true, null, new FormData());
  else if (a.tipo === 'precio_propuesta') r = await responderPropuesta(a.ref_id, 'aprobar', '');
  else return { ok: false, mensaje: 'Esta alarma se resuelve en su pantalla.' };
  if (r.ok) {
    // Cierra la alarma al momento (sin esperar el minuto de la revisión automática).
    const { error: errorRefrescar } = await supabase.rpc('alarmas_refrescar');
    // No bloquea: lo principal ya se guardó y la revisión de cada minuto vuelve a aplicarlo.
    if (errorRefrescar) console.error(`No se refrescaron las alarmas al momento: ${mensajeError(errorRefrescar)}`);
    refrescar();
  }
  return { ok: r.ok, mensaje: r.mensaje };
}

/** E3: guarda este navegador para recibir avisos al celular. */
export async function suscribirAvisos(s: { endpoint: string; p256dh: string; auth: string; agente: string }): Promise<ResultadoAlarma> {
  if (!/^https:\/\//.test(s.endpoint) || !s.p256dh || !s.auth) return { ok: false, mensaje: 'El navegador no entregó una suscripción válida.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alarmas_suscribir', { p_endpoint: s.endpoint, p_p256dh: s.p256dh, p_auth: s.auth, p_agente: s.agente.slice(0, 200) });
  if (error) return { ok: false, mensaje: error.message.includes('Could not find') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  return { ok: true, mensaje: 'Avisos activos en este celular.' };
}

/** E3: deja de enviar avisos a este navegador. */
export async function desuscribirAvisos(endpoint: string): Promise<ResultadoAlarma> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('alarmas_desuscribir', { p_endpoint: endpoint });
  if (error) return { ok: false, mensaje: amable(error.message) };
  return { ok: true, mensaje: 'Este celular ya no recibe avisos.' };
}
