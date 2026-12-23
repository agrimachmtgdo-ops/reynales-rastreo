import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { completas, todasLasFilas } from './paginar';
import { COLUMNAS_DESPACHO, type CamionDespacho } from './pedidos';
import type { EnvioCartera, PedidoCartera } from './cartera';
import { tramosPlaneados, ventaLocalReconocida } from './tramosPlaneados';

interface FilaPedido {
  id: string; codigo: string; orden_compra: string | null; estado: string; incoterm: string; toneladas: number; tolerancia_pct?: number | null;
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
  // Todos los abiertos, por páginas: uno antiguo en riesgo no puede quedar fuera del total.
  const leer = (d: number, h: number) => {
    let consulta = supabase.from('pedidos')
    .select('id, codigo, orden_compra, estado, incoterm, toneladas, tolerancia_pct, entrega_hasta, cliente_id, producto, cliente:clientes(razon_social), catalogo:productos(nombre), destino:ubicaciones!pedidos_destino_id_fkey(nombre, pais), envios:programa_envios(id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)')
    .in('estado', ['confirmado', 'en_ejecucion'])
    .order('codigo').order('id');
    if (filtro.cliente) consulta = consulta.eq('cliente_id', filtro.cliente);
    if (filtro.producto) consulta = consulta.eq('producto_id', filtro.producto);
    return consulta.range(d, h);
  };
  let borradoresQ = supabase.from('pedidos').select('id', { count: 'exact', head: true }).eq('estado', 'borrador');
  if (filtro.cliente) borradoresQ = borradoresQ.eq('cliente_id', filtro.cliente);
  const [{ data, error }, { count }] = await Promise.all([completas(leer), borradoresQ]);
  if (error) return { pedidos: [], borradores: 0, error: detalleError(error) };
  const filas = (data ?? []) as unknown as FilaPedido[];

  // Camiones de todos los tramos de cada envío (el 1 sale de fábrica; el último entrega si hay transbordo).
  const idsEnvio = filas.flatMap((p) => p.envios.map((e) => e.id));
  const camiones = new Map<string, CamionDespacho[]>();
  for (let i = 0; i < idsEnvio.length; i += 200) {
    // En páginas: 200 envíos pueden tener más de 1.000 camiones (R1, QA-R8).
    const { filas: cam, error: errCam } = await todasLasFilas((d, h) => supabase.from('asignaciones')
      .select(`${COLUMNAS_DESPACHO}, mision:misiones!inner(envio_id)`).in('mision.envio_id', idsEnvio.slice(i, i + 200)).order('id').range(d, h));
    if (errCam) return { pedidos: [], borradores: 0, error: errCam };
    for (const c of cam as unknown as (CamionDespacho & { mision: { envio_id: string } | null })[]) {
      const k = c.mision?.envio_id;
      if (k) {
        const { mision: _m, ...camion } = c;
        camiones.set(k, [...(camiones.get(k) ?? []), camion]);
      }
    }
  }

  const [tramos, locales] = await Promise.all([tramosPlaneados(supabase, idsEnvio), ventaLocalReconocida(supabase, filas.map((p) => p.id))]);

  return {
    borradores: count ?? 0,
    pedidos: filas.map((p) => ({
      id: p.id, codigo: p.codigo, orden_compra: p.orden_compra, estado: p.estado, incoterm: p.incoterm,
      toneladas: Number(p.toneladas), tolerancia_pct: p.tolerancia_pct ?? null, entrega_hasta: p.entrega_hasta, cliente_id: p.cliente_id,
      cliente: p.cliente?.razon_social ?? '—',
      producto: p.catalogo?.nombre ?? p.producto ?? 'Sin producto',
      destino: p.destino ? `${p.destino.nombre} (${p.destino.pais})` : '—',
      venta_local: locales.get(p.id),
      envios: p.envios.map((e) => ({ ...e, toneladas: Number(e.toneladas), camiones: camiones.get(e.id) ?? [], tramos: tramos.get(e.id) ?? 1 })),
    })),
  };
}
