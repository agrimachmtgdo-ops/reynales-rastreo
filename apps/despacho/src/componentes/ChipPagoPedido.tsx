import { SEMAFORO, type Semaforo } from '@/lib/cobranzas';
import { detalleError, esFuncionFaltante } from '@/lib/errores';

/** Pago del pedido visto desde Almacén o la misión: solo el semáforo, sin montos (K3, aprobado 2026-12-13). */
export interface PagoPedido { semaforo: Semaforo; anticipadoSinPago: boolean; sinComprobar?: boolean }

export const AVISO_SIN_COMPROBAR = 'No se pudo comprobar el pago del pedido: consulte a Tesorería antes de que salga.';
export const AVISO_ANTICIPADO = 'Anticipado sin pago confirmado: avise a Tesorería antes de que salga (no bloquea la carga).';

/** Lee el semáforo de pago de varios pedidos (función pagos_pedidos_almacen, sin montos). */
export async function leerPagosPedidos(
  supabase: { rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: unknown }> },
  ids: string[],
): Promise<Map<string, PagoPedido>> {
  if (!ids.length) return new Map();
  const { data, error } = await supabase.rpc('pagos_pedidos_almacen', { p_pedidos: ids });
  if (error && !esFuncionFaltante(error) && (error as { code?: string }).code !== '42501') {
    // Un corte no es «sin cuotas»: el chip dice que no se pudo comprobar.
    detalleError(error);
    return new Map(ids.map((id) => [id, { semaforo: 'pendiente', anticipadoSinPago: false, sinComprobar: true }]));
  }
  if (error || !Array.isArray(data)) return new Map();
  return new Map((data as { pedido_id: string; semaforo: Semaforo; anticipado_sin_pago: boolean }[])
    .map((x) => [x.pedido_id, { semaforo: x.semaforo, anticipadoSinPago: !!x.anticipado_sin_pago }]));
}

/** Chip del semáforo de pago; no muestra nada si el pedido no tiene cuotas de cobro. */
export default function ChipPagoPedido({ pago, conAviso = false }: { pago?: PagoPedido; conAviso?: boolean }) {
  if (pago?.sinComprobar) return <span className="semaforo-pago sin" title={AVISO_SIN_COMPROBAR}>Pago sin comprobar</span>;
  if (!pago || pago.semaforo === 'sin_cuotas') return null;
  const s = SEMAFORO[pago.semaforo] ?? SEMAFORO.pendiente;
  return (
    <>
      <span className={pago.anticipadoSinPago ? SEMAFORO.vencido.clase : s.clase} title="Estado del cobro del pedido (sin montos)">{pago.anticipadoSinPago ? 'Anticipado sin pago' : s.texto}</span>
      {conAviso && pago.anticipadoSinPago && <span className="aviso-anticipado" role="note">{AVISO_ANTICIPADO}</span>}
    </>
  );
}
