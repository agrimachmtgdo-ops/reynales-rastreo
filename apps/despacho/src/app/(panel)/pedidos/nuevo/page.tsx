import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioPedido from '@/componentes/FormularioPedido';
import { opcionesPedido, permisosPedidos } from '@/lib/pedidosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cotizacionesLibres, type CotizacionAprobada, type PedidoAbierto } from '@/lib/nuevoPedido';
import { codigoCotizacion } from '@/lib/cotizaciones';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevoPedido() {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Nuevo pedido</h1><p>Solo el administrador o un comercial cargan pedidos.</p><Link href="/pedidos">Volver a pedidos</Link></section></>;
  }
  const supabase = await crearClienteServidor();
  const [{ clientes, ubicaciones, productos }, { data: recientes }, { data: abiertos }, { data: aprobadas }] = await Promise.all([
    opcionesPedido(),
    // Último pedido de cada cliente: para sugerir producto, destino e Incoterm al elegirlo.
    supabase.from('pedidos').select('cliente_id, producto, destino_id, incoterm').neq('estado', 'cancelado')
      .order('creado_en', { ascending: false }).limit(300),
    // Pedidos abiertos: para avisar si ya hay uno del mismo cliente y producto (con su saldo sin programar).
    supabase.from('pedidos').select('id, codigo, cliente_id, producto, toneladas, envios:programa_envios(toneladas, estado)')
      .in('estado', ['borrador', 'confirmado', 'en_ejecucion']).is('cerrado_en', null).limit(500),
    // Cotizaciones aprobadas (logística no las ve: queda vacío). Se ofrecen las que aún no tienen pedido.
    supabase.from('cotizaciones')
      .select('id, anio, numero, version, cliente_id, incoterm, lugar_id, despacho_desde, despacho_hasta, pedido_id, lugar:ubicaciones!cotizaciones_lugar_id_fkey(nombre, ciudad, pais), lineas:cotizacion_lineas!cotizacion_lineas_cotizacion_id_fkey(orden, toneladas, presentacion, pedido_id, producto:productos(nombre))')
      .eq('estado', 'aprobada').order('anio', { ascending: false }).order('numero', { ascending: false }).limit(200),
  ]);
  type FilaCot = {
    id: string; anio: number | null; numero: number | null; version: number; cliente_id: string; incoterm: string; lugar_id: string | null;
    despacho_desde: string | null; despacho_hasta: string | null; pedido_id: string | null;
    lugar: { nombre: string; ciudad: string | null; pais: string } | null;
    lineas: { orden: number; toneladas: number; presentacion: string | null; pedido_id: string | null; producto: { nombre: string } | null }[];
  };
  const filas = (aprobadas ?? []) as unknown as FilaCot[];
  const idsPedido = [...new Set(filas.flatMap((c) => [c.pedido_id, ...c.lineas.map((l) => l.pedido_id)]).filter((x): x is string => !!x))];
  const { data: estados } = idsPedido.length ? await supabase.from('pedidos').select('id, estado').in('id', idsPedido) : { data: [] };
  const estadoDe = new Map(((estados ?? []) as { id: string; estado: string }[]).map((x) => [x.id, x.estado]));
  // Un pedido que no se ve (sin permiso) cuenta como vivo: no se ofrece generar otro.
  const est = (idp: string | null) => (idp ? estadoDe.get(idp) ?? 'desconocido' : null);
  const cotizaciones = cotizacionesLibres(filas.map((c): CotizacionAprobada => ({
    id: c.id, codigo: codigoCotizacion({ anio: c.anio, numero: c.numero, version: c.version }, false) ?? 'sin número',
    cliente_id: c.cliente_id, incoterm: c.incoterm, lugar_id: c.lugar_id, lugar: c.lugar, despacho_desde: c.despacho_desde, despacho_hasta: c.despacho_hasta,
    pedidoEstado: est(c.pedido_id),
    lineas: [...c.lineas].sort((a, b) => a.orden - b.orden)
      .map((l) => ({ producto: l.producto?.nombre ?? '—', toneladas: Number(l.toneladas), presentacion: l.presentacion, pedidoEstado: est(l.pedido_id) })),
  })));
  const ultimos: Record<string, { producto: string; destino_id: string; incoterm: string }> = {};
  for (const r of (recientes ?? []) as { cliente_id: string; producto: string; destino_id: string; incoterm: string }[]) {
    if (!ultimos[r.cliente_id]) ultimos[r.cliente_id] = { producto: r.producto, destino_id: r.destino_id, incoterm: r.incoterm };
  }
  return (
    <>
    <AvisoLectura />
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › Nuevo pedido</p>
          <h1>Nuevo pedido</h1>
          <p className="ayuda">Registre lo que pidió el cliente. Se guarda como borrador y se abre su ficha: desde ahí se confirma y se programan los envíos.</p>
        </div>
      </div>
      {clientes.length === 0
        ? <section className="tarjeta"><p>No tiene clientes disponibles. Pida al administrador que le asigne clientes en Catálogos → Clientes.</p></section>
        : <FormularioPedido id={null} clientes={clientes} ubicaciones={ubicaciones} productos={productos} ultimos={ultimos} abiertos={(abiertos ?? []) as PedidoAbierto[]} cotizaciones={cotizaciones} />}
    </div>
    </>
  );
}
