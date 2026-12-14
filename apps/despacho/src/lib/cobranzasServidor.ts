import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { AbonoCxc, AjusteCxc, AplicacionCxc, CuotaCxc } from '@/lib/cobranzas';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

const n = (v: unknown) => (v === null || v === undefined ? 0 : Number(v));
const fechaLaPaz = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
const nn = (v: unknown) => (v === null || v === undefined ? null : Number(v));

export const COLUMNAS_ABONO =
  'id, cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion, banco_origen, ordenante, glosa, comprobante_ruta, origen, estado, registrado_en, anulado_motivo, rechazado_motivo, monto_declarado';

export function leerCuotas(data: unknown): CuotaCxc[] {
  return ((data ?? []) as Record<string, unknown>[]).map((q) => ({
    ...(q as unknown as CuotaCxc),
    numero: n(q.numero), toneladas: nn(q.toneladas), precio_t: nn(q.precio_t), monto: n(q.monto), ajustes: n(q.ajustes),
    pagado: n(q.pagado), pagado_confirmado: n(q.pagado_confirmado), saldo: n(q.saldo), vence_dias: nn(q.vence_dias), dias_vencida: nn(q.dias_vencida),
    saldo_confirmado: q.saldo_confirmado === null || q.saldo_confirmado === undefined ? undefined : Number(q.saldo_confirmado),
  }));
}

export function leerAbonos(data: unknown): AbonoCxc[] {
  return ((data ?? []) as Record<string, unknown>[]).map((b) => ({ ...(b as unknown as AbonoCxc), monto: n(b.monto), tipo_cambio: n(b.tipo_cambio), monto_declarado: nn(b.monto_declarado) }));
}

/** Cuotas, abonos, aplicaciones y ajustes visibles (de un cliente o de todos). Sin la migración, error = true. */
export async function leerCuentaCliente(supabase: ClienteServidor, cliente: string | null) {
  const abonosQ = supabase.from('cxc_abonos').select(COLUMNAS_ABONO).order('fecha_valor', { ascending: false }).limit(2000);
  const ajustesQ = supabase.from('cxc_ajustes').select('id, cliente_id, cuota_id, tipo, monto, motivo, estado, propuesto_en, resuelto_en, documento_id').order('propuesto_en', { ascending: false });
  const altasQ = supabase.from('cxc_cuotas').select('id, creado_en');
  const [cq, ab, ap, aj, al] = await Promise.all([
    supabase.rpc('cuotas_cxc', { p_cliente: cliente, p_pedido: null }),
    cliente ? abonosQ.eq('cliente_id', cliente) : abonosQ,
    supabase.from('cxc_aplicaciones').select('id, abono_id, cuota_id, monto').order('creado_en'),
    cliente ? ajustesQ.eq('cliente_id', cliente) : ajustesQ,
    cliente ? altasQ.eq('cliente_id', cliente) : altasQ,
  ]);
  // R3 · fecha de alta de cada cuota (fecha del cargo mientras no tenga factura), en hora de La Paz.
  const alta = new Map(((al.data ?? []) as { id: string; creado_en: string }[]).map((x) => [x.id, fechaLaPaz(x.creado_en)]));
  return {
    error: cq.error ?? ab.error ?? null,
    cuotas: leerCuotas(cq.data).map((q) => ({ ...q, creado_el: alta.get(q.id) ?? null })),
    abonos: leerAbonos(ab.data),
    aplicaciones: ((ap.data ?? []) as Record<string, unknown>[]).map((a) => ({ ...(a as unknown as AplicacionCxc), monto: n(a.monto) })),
    ajustes: ((aj.data ?? []) as Record<string, unknown>[]).map((a) => ({ ...(a as unknown as AjusteCxc), monto: n(a.monto) })),
  };
}
