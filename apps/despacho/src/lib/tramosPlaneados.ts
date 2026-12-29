import type { SupabaseClient } from '@supabase/supabase-js';
import { todasLasFilas } from './paginar.ts';

/**
 * Último tramo previsto de cada envío (1 sin transbordo, 2 o 3 con transbordo), según los tramos de su
 * misión y los pedidos de camiones vivos. Mismo criterio que la función ultimo_tramo_envio de la base.
 * Con esto, «entregado» no cuenta la llegada del tramo 1 a El Alto como entrega al cliente.
 * Un envío con entrega histórica reconocida por Gerencia terminó en el tramo 1, aunque tuviera transbordo previsto.
 */
export async function tramosPlaneados(supabase: SupabaseClient, ids: string[]): Promise<Map<string, number>> {
  const r = new Map<string, number>();
  const subir = (id: string | null | undefined, n: number) => { if (id) r.set(id, Math.max(r.get(id) ?? 1, n)); };
  for (let i = 0; i < ids.length; i += 200) {
    const lote = ids.slice(i, i + 200);
    const [{ data: mis }, { data: sol }, { data: reg }] = await Promise.all([
      supabase.from('misiones').select('envio_id, tramos(numero)').in('envio_id', lote).neq('etapa', 'cancelado'),
      supabase.from('solicitudes_camiones').select('envio_id, tramo, hasta_id').in('envio_id', lote).in('estado', ['pedido', 'confirmado']),
      // Sin la migración de regularizaciones la consulta falla y no hay ninguna: el resto sigue igual.
      supabase.from('regularizacion_envios').select('envio_id').in('envio_id', lote).eq('activa', true),
    ]);
    for (const m of (mis ?? []) as { envio_id: string | null; tramos: { numero: number }[] | null }[]) {
      for (const t of m.tramos ?? []) subir(m.envio_id, Number(t.numero) || 1);
    }
    for (const s of (sol ?? []) as { envio_id: string; tramo: number; hasta_id: string | null }[]) {
      subir(s.envio_id, Number(s.tramo) > 1 ? Number(s.tramo) : s.hasta_id ? 2 : 1);
    }
    for (const e of (reg ?? []) as { envio_id: string }[]) r.set(e.envio_id, 1);
  }
  return r;
}

/** Toneladas de cada pedido cubiertas con notas de venta local, reconocidas por Gerencia. */
export async function ventaLocalReconocida(supabase: SupabaseClient, pedidos: string[]): Promise<Map<string, number>> {
  const r = new Map<string, number>();
  for (let i = 0; i < pedidos.length; i += 200) {
    const { filas } = await todasLasFilas((d, h) => supabase.from('regularizacion_ventas').select('pedido_id, kg').in('pedido_id', pedidos.slice(i, i + 200)).eq('activa', true).order('nota_id').range(d, h));
    for (const v of filas as { pedido_id: string; kg: number }[]) r.set(v.pedido_id, (r.get(v.pedido_id) ?? 0) + Number(v.kg) / 1000);
  }
  return r;
}
