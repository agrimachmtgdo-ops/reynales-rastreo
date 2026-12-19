'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerNumero } from '@/lib/numeros';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de E4b (20280206000100_erp_e4b_credito_gestion.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/cobranzas', 'layout');
  revalidatePath('/pedidos', 'layout');
}

/** Gerencia fija (o quita, con el campo vacío) el límite de crédito de un cliente en una moneda. */
export async function guardarLimite(cliente: string, moneda: 'USD' | 'BOB', _: Resultado | null, f: FormData): Promise<Resultado> {
  const t = texto(f, 'limite');
  const limite = t == null ? null : leerNumero(t);
  if (t != null && (limite == null || Number.isNaN(limite) || limite < 0)) {
    return { ok: false, mensaje: 'Escriba el límite (0 o más), o déjelo vacío para quitarlo.', campo: 'limite', errorCampo: 'Número de 0 o más.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_limite_credito', { p_cliente: cliente, p_moneda: moneda, p_limite: limite, p_nota: texto(f, 'nota') });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: limite == null ? 'Límite quitado: el cliente queda sin crédito (solo anticipado o con aprobación).' : 'Límite guardado.' };
}

/** El comercial pide a gerencia aprobar un pedido que pasa el límite. */
export async function solicitarCredito(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Explique por qué conviene darle crédito (al menos 10 letras).', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('solicitar_credito_pedido', { p_pedido: pedido, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Solicitud enviada a gerencia. Cuando la apruebe, podrá confirmar el pedido.' };
}

/** Gerencia aprueba o rechaza un pedido que pasa el límite. */
export async function resolverCredito(id: string, aprobar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!aprobar && (!nota || nota.length < 5)) return { ok: false, mensaje: 'Explique por qué la rechaza.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('resolver_credito_pedido', { p_id: id, p_aprobar: aprobar, p_nota: nota });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: aprobar ? 'Aprobado: el pedido ya se puede confirmar.' : 'Rechazado: el pedido sigue en borrador (puede pasarse a anticipado).' };
}

/** Anota una gestión de cobranza: contacto, promesa de pago o disputa. */
export async function registrarGestion(cliente: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  const detalle = texto(f, 'detalle');
  if (!tipo) return { ok: false, mensaje: 'Elija el tipo de gestión.', campo: 'tipo', errorCampo: 'Dato obligatorio.' };
  if (!detalle) return { ok: false, mensaje: 'Escriba qué pasó.', campo: 'detalle', errorCampo: 'Dato obligatorio.' };
  const monto = texto(f, 'promesa_monto');
  const promesaMonto = monto == null ? null : leerNumero(monto);
  if (tipo === 'promesa' && (promesaMonto == null || Number.isNaN(promesaMonto) || promesaMonto <= 0)) {
    return { ok: false, mensaje: 'Escriba cuánto promete pagar.', campo: 'promesa_monto', errorCampo: 'Número mayor que cero.' };
  }
  if (tipo === 'promesa' && !texto(f, 'promesa_fecha')) {
    return { ok: false, mensaje: 'Escriba cuándo promete pagar.', campo: 'promesa_fecha', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_gestion_cobranza', {
    p: {
      cliente_id: cliente, tipo, medio: texto(f, 'medio') ?? 'otro', fecha: texto(f, 'fecha'), detalle,
      promesa_monto: tipo === 'promesa' ? promesaMonto : null, promesa_moneda: texto(f, 'promesa_moneda'), promesa_fecha: texto(f, 'promesa_fecha'),
      proxima_accion: texto(f, 'proxima_accion'), proxima_fecha: texto(f, 'proxima_fecha'),
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Gestión anotada.' };
}

/** Cierra una gestión (promesa cumplida o incumplida; contacto o disputa cerrada). */
export async function cerrarGestion(id: string, estado: 'cumplida' | 'incumplida' | 'cerrada', _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_gestion_cobranza', { p_id: id, p_estado: estado, p_nota: texto(f, 'nota') });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Gestión cerrada.' };
}
