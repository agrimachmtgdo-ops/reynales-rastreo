import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { AbonoCxc, AjusteCxc, AplicacionCxc, CuotaCxc } from '@/lib/cobranzas';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

const n = (v: unknown) => (v === null || v === undefined ? 0 : Number(v));
const nn = (v: unknown) => (v === null || v === undefined ? null : Number(v));

export const COLUMNAS_ABONO =
  'id, cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion, banco_origen, ordenante, glosa, comprobante_ruta, origen, estado, registrado_en, anulado_motivo';

export function leerCuotas(data: unknown): CuotaCxc[] {
  return ((data ?? []) as Record<string, unknown>[]).map((q) => ({
    ...(q as unknown as CuotaCxc),
    numero: n(q.numero), toneladas: nn(q.toneladas), precio_t: nn(q.precio_t), monto: n(q.monto), ajustes: n(q.ajustes),
    pagado: n(q.pagado), pagado_confirmado: n(q.pagado_confirmado), saldo: n(q.saldo), vence_dias: nn(q.vence_dias), dias_vencida: nn(q.dias_vencida),
  }));
}

export function leerAbonos(data: unknown): AbonoCxc[] {
  return ((data ?? []) as Record<string, unknown>[]).map((b) => ({ ...(b as unknown as AbonoCxc), monto: n(b.monto), tipo_cambio: n(b.tipo_cambio) }));
}

/** Cuotas, abonos, aplicaciones y ajustes visibles (de un cliente o de todos). Sin la migración, error = true. */
export async function leerCuentaCliente(supabase: ClienteServidor, cliente: string | null) {
  const abonosQ = supabase.from('cxc_abonos').select(COLUMNAS_ABONO).order('fecha_valor', { ascending: false }).limit(2000);
  const ajustesQ = supabase.from('cxc_ajustes').select('id, cliente_id, cuota_id, tipo, monto, motivo, estado, propuesto_en, resuelto_en').order('propuesto_en', { ascending: false });
  const [cq, ab, ap, aj] = await Promise.all([
    supabase.rpc('cuotas_cxc', { p_cliente: cliente, p_pedido: null }),
    cliente ? abonosQ.eq('cliente_id', cliente) : abonosQ,
    supabase.from('cxc_aplicaciones').select('abono_id, cuota_id, monto'),
    cliente ? ajustesQ.eq('cliente_id', cliente) : ajustesQ,
  ]);
  return {
    error: cq.error ?? ab.error ?? null,
    cuotas: leerCuotas(cq.data),
    abonos: leerAbonos(ab.data),
    aplicaciones: ((ap.data ?? []) as Record<string, unknown>[]).map((a) => ({ ...(a as unknown as AplicacionCxc), monto: n(a.monto) })),
    ajustes: ((aj.data ?? []) as Record<string, unknown>[]).map((a) => ({ ...(a as unknown as AjusteCxc), monto: n(a.monto) })),
  };
}
