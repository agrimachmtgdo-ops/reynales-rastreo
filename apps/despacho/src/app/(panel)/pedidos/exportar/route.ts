import { hoyLaPaz } from '@/lib/cotizaciones';
import { empresaPublica } from '@/lib/empresa';
import { mensajeLectura } from '@/lib/errores';
import { libroPedidos, type CondicionPedido } from '@/lib/listasExportar';
import { completasDe } from '@/lib/paginar';
import { leerListaPedidos } from '@/lib/pedidosLista';
import { consultarPermisos } from '@/lib/permisosServidor';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Lista de pedidos en Excel: lo que da el filtro de la pantalla, completo. El precio solo lo lleva quien ve precios. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const filtros = { estado: sp.get('estado') ?? undefined, cliente: sp.get('cliente') ?? undefined, q: sp.get('q') ?? undefined };
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.perfiles.length) return new Response('No tiene permiso para descargar los pedidos.', { status: 403 });
  const hoy = hoyLaPaz();
  const leida = await leerListaPedidos(supabase, filtros, hoy, true);
  if ('error' in leida) return new Response(mensajeLectura('la lista de pedidos', { code: leida.codigo, message: leida.error }), { status: 500 });
  if (leida.lista.errorAvance) return new Response('No se generó el archivo: no se pudo leer lo despachado y el avance saldría en cero. Vuelva a intentarlo.', { status: 500 });
  const { lista } = leida;

  let condiciones: Map<string, CondicionPedido> | null = null;
  if (permisos.vePrecios) {
    // La base entrega el precio solo de los clientes que el usuario puede ver.
    const { data, error } = await completasDe(lista.pedidos.map((p) => p.id), (ids, d, h) => supabase.from('condiciones_pedido')
      .select('pedido_id, precio_t, moneda').in('pedido_id', ids).order('pedido_id').range(d, h));
    if (error) return new Response(mensajeLectura('los precios de los pedidos', error), { status: 500 });
    condiciones = new Map((data as CondicionPedido[]).map((c) => [c.pedido_id, c]));
  }
  const { data: cliente } = filtros.cliente ? await supabase.from('clientes').select('razon_social').eq('id', filtros.cliente).maybeSingle() : { data: null };
  const libro = libroPedidos({ empresa: (await empresaPublica()).nombre_corto, emitido: new Date(), filtros, cliente: cliente?.razon_social ?? null, lista, condiciones });
  return respuestaXlsx(libro, `pedidos-${hoy}.xlsx`);
}

export const GET = descarga(generar);
