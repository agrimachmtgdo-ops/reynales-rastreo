import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { CamionDespacho } from './pedidos';
import type { EnvioCartera, PedidoCartera } from './cartera';

interface FilaPedido {
  id: string; codigo: string; orden_compra: string | null; estado: string; incoterm: string; toneladas: number;
  entrega_hasta: string | null; cliente_id: string; producto: string | null;
  cliente: { razon_social: string } | null;
  catalogo: { nombre: string } | null;
  destino: { nombre: string; pais: string } | null;
  envios: Omit<EnvioCartera, 'camiones'>[];
}

/**
 * Pedidos abiertos (confirmados y en ejecución) con sus envíos y los camiones que salieron de fábrica.
 * Las reglas de acceso de la base se aplican igual que en Pedidos: comercial ve solo sus clientes.
 */
export async function cargarCartera(filtro: { cliente?: string; producto?: string } = {}): Promise<{ pedidos: PedidoCartera[]; borradores: number; error?: string }> {
  const supabase = await crearClienteServidor();
  let consulta = supabase.from('pedidos')
    .select('id, codigo, orden_compra, estado, incoterm, toneladas, entrega_hasta, cliente_id, producto, cliente:clientes(razon_social), catalogo:productos(nombre), destino:ubicaciones(nombre, pais), envios:programa_envios(id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)')
    .in('estado', ['confirmado', 'en_ejecucion'])
    .order('codigo')
    .limit(1000);
  if (filtro.cliente) consulta = consulta.eq('cliente_id', filtro.cliente);
  if (filtro.producto) consulta = consulta.eq('producto_id', filtro.producto);
  let borradoresQ = supabase.from('pedidos').select('id', { count: 'exact', head: true }).eq('estado', 'borrador');
  if (filtro.cliente) borradoresQ = borradoresQ.eq('cliente_id', filtro.cliente);
  const [{ data, error }, { count }] = await Promise.all([consulta, borradoresQ]);
  if (error) return { pedidos: [], borradores: 0, error: error.message };
  const filas = (data ?? []) as unknown as FilaPedido[];

  // Camiones del tramo 1 de cada envío (los que salen de fábrica).
  const idsEnvio = filas.flatMap((p) => p.envios.map((e) => e.id));
  const camiones = new Map<string, CamionDespacho[]>();
  for (let i = 0; i < idsEnvio.length; i += 200) {
    const { data: cam, error: errCam } = await supabase.from('asignaciones')
      .select('etapa, toneladas_cargadas, mision:misiones!inner(envio_id)').eq('tramo', 1).in('mision.envio_id', idsEnvio.slice(i, i + 200));
    if (errCam) return { pedidos: [], borradores: 0, error: errCam.message };
    for (const c of (cam ?? []) as unknown as (CamionDespacho & { mision: { envio_id: string } | null })[]) {
      const k = c.mision?.envio_id;
      if (k) camiones.set(k, [...(camiones.get(k) ?? []), { etapa: c.etapa, toneladas_cargadas: c.toneladas_cargadas }]);
    }
  }

  return {
    borradores: count ?? 0,
    pedidos: filas.map((p) => ({
      id: p.id, codigo: p.codigo, orden_compra: p.orden_compra, estado: p.estado, incoterm: p.incoterm,
      toneladas: Number(p.toneladas), entrega_hasta: p.entrega_hasta, cliente_id: p.cliente_id,
      cliente: p.cliente?.razon_social ?? '—',
      producto: p.catalogo?.nombre ?? p.producto ?? 'Sin producto',
      destino: p.destino ? `${p.destino.nombre} (${p.destino.pais})` : '—',
      envios: p.envios.map((e) => ({ ...e, toneladas: Number(e.toneladas), camiones: camiones.get(e.id) ?? [] })),
    })),
  };
}
