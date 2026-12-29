'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { textoReserva } from '@/lib/existencias';

/** F5 · Reservas y decisiones de Calidad. Las reglas y permisos viven en la base (20280508000100). */
const texto = (f: FormData, k: string) => { const v = f.get(k); return typeof v === 'string' && v.trim() ? v.trim() : null; };
const numero = (f: FormData, k: string) => {
  const v = texto(f, k);
  if (!v) return null;
  const n = Number(/^\d{1,3}(\.\d{3})+$/.test(v) ? v.replace(/\./g, '') : v.replace(',', '.'));
  return Number.isFinite(n) ? n : null;
};
type Respuesta = { data: unknown; error: { code?: string; message: string } | null };

async function terminar(f: FormData, r: Respuesta, ok: (data: unknown) => string): Promise<never> {
  const v = texto(f, 'volver') ?? '';
  const base = /^\/existencias(\/[a-z]+)?(\?q=[\w%.+-]*)?$/.test(v) ? v : '/existencias';
  if (!r.error) revalidatePath('/existencias', 'layout');
  redirect(`${base}${base.includes('?') ? '&' : '?'}${r.error ? `error=${encodeURIComponent(mensajeError(r.error))}` : `ok=${encodeURIComponent(ok(r.data))}`}`);
}

export async function reservar(f: FormData) {
  const s = await crearClienteServidor();
  const r = await s.rpc('exi_reservar', { p: { pedido_id: texto(f, 'pedido'), linea_id: texto(f, 'linea'), unidad_id: texto(f, 'unidad'), lote_id: texto(f, 'lote'), presentacion: texto(f, 'presentacion'), cantidad: numero(f, 'cantidad'), uid: texto(f, 'uid') } });
  await terminar(f, r, (d) => textoReserva(d as Parameters<typeof textoReserva>[0]));
}
/** Vuelve a apartar lo liberado de una reserva; con el pedido cerrado, la base lo rechaza. */
export async function reabrirReserva(f: FormData) {
  const s = await crearClienteServidor();
  await terminar(f, await s.rpc('exi_reserva_reabrir', { p_id: texto(f, 'id'), p_cantidad: numero(f, 'cantidad'), p_motivo: texto(f, 'motivo'), p_uid: texto(f, 'uid') }), () => 'Reserva reabierta: queda anotado quién y por qué.');
}
export async function liberarReserva(f: FormData) {
  const s = await crearClienteServidor();
  await terminar(f, await s.rpc('exi_reserva_liberar', { p_id: texto(f, 'id'), p_cantidad: numero(f, 'cantidad'), p_motivo: texto(f, 'motivo') }), () => 'Reserva liberada: lo no cargado vuelve a disponible.');
}
export async function retenerParte(f: FormData) {
  const s = await crearClienteServidor();
  await terminar(f, await s.rpc('exi_retener', { p_lote: texto(f, 'id'), p_cantidad: numero(f, 'cantidad'), p_motivo: texto(f, 'motivo') }), () => 'Retenido: ya no se ofrece para la venta.');
}
export async function liberarParte(f: FormData) {
  const s = await crearClienteServidor();
  await terminar(f, await s.rpc('exi_liberar_parcial', { p_lote: texto(f, 'id'), p_cantidad: numero(f, 'cantidad'), p_motivo: texto(f, 'motivo'), p_nave: texto(f, 'nave') }), () => 'Parte liberada. El resto sigue retenido.');
}
export async function decidirRetencion(f: FormData) {
  const s = await crearClienteServidor();
  await terminar(f, await s.rpc('exi_retencion_decidir', { p_id: texto(f, 'id'), p_decision: texto(f, 'decision'), p_cantidad: numero(f, 'cantidad'), p_motivo: texto(f, 'motivo') }),
    (d) => (d === 'liberada' ? 'Liberado: vuelve a disponible.' : d === 'por_aprobar' ? 'La baja pasa el límite del lote y espera aprobación en Ajustes por aprobar.' : 'Dado de baja del lote.'));
}
/** Cambia solo el control indicado; el otro queda igual. */
export async function guardarControl(f: FormData) {
  const s = await crearClienteServidor();
  const valor = texto(f, 'valor') === 'si';
  await terminar(f, await s.rpc('exi_politica_guardar', texto(f, 'control') === 'calidad' ? { p_calidad: valor } : { p_proteger: valor }), () => 'Control actualizado.');
}
