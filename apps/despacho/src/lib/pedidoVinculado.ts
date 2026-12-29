/** Pedido nuevo creado a partir de uno cancelado: un pedido cancelado no se reabre. */
import { formatoFecha } from './pedidos.ts';

export interface PedidoVinculado { id: string; codigo: string; estado: string; motivo: string; creado_en: string; usuario: string | null }
/** Lo que devuelve `pedido_vinculos`. */
export interface VinculosPedido {
  /** Está cancelado, no tiene otro que lo reemplace y quien mira puede crear pedidos de ese cliente. */
  puede: boolean;
  pendiente_t: number;
  anterior: PedidoVinculado | null;
  nuevos: PedidoVinculado[];
}
/** Datos del pedido cancelado que necesita el formulario. `uid` identifica la solicitud: con un reintento no se crea otro. */
export interface PedidoAnterior { id: string; codigo: string; toneladas: number; pendiente: number; cancelado: string | null; conCondiciones: boolean; uid: string }

export const LARGO_MOTIVO_VINCULO = 10;

/** Una base sin la migración no devuelve nada: la ficha sigue como antes. */
export function leerVinculos(datos: unknown): VinculosPedido | null {
  if (!datos || typeof datos !== 'object') return null;
  const v = datos as Partial<VinculosPedido>;
  return { puede: v.puede === true, pendiente_t: Number(v.pendiente_t ?? 0), anterior: v.anterior ?? null, nuevos: Array.isArray(v.nuevos) ? v.nuevos : [] };
}

/** «PED-12 · 03/12/2026 · Nombre · motivo». */
export const detalleVinculo = (v: PedidoVinculado): string =>
  [formatoFecha(new Date(v.creado_en).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' })), v.usuario ?? 'usuario dado de baja', v.motivo].join(' · ');

export interface FilaVinculo { pedido_anterior_id: string; pedido_nuevo_id: string; anterior: { codigo: string } | null; nuevo: { codigo: string; estado: string } | null }

/** Para la lista: «Reemplaza a PED-1» y «Reemplazado por PED-2», por pedido. Un reemplazo también cancelado no se nombra. */
export function textoVinculos(filas: FilaVinculo[]): Map<string, string> {
  const t = new Map<string, string[]>();
  const poner = (id: string, x: string) => t.set(id, [...(t.get(id) ?? []), x]);
  for (const f of filas) {
    if (f.anterior) poner(f.pedido_nuevo_id, `Reemplaza a ${f.anterior.codigo}`);
    if (f.nuevo && f.nuevo.estado !== 'cancelado') poner(f.pedido_anterior_id, `Reemplazado por ${f.nuevo.codigo}`);
  }
  return new Map([...t].map(([id, x]) => [id, x.join(' · ')]));
}
