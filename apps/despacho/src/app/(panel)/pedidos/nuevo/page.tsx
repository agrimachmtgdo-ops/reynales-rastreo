import { randomUUID } from 'node:crypto';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioPedido from '@/componentes/FormularioPedido';
import { opcionesPedido, permisosPedidos } from '@/lib/pedidosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cotizacionesLibres, type CotizacionAprobada, type PedidoAbierto } from '@/lib/nuevoPedido';
import { completas, completasDe } from '@/lib/paginar';
import { leerVinculos } from '@/lib/pedidoVinculado';
import { codigoCotizacion } from '@/lib/cotizaciones';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevoPedido({ searchParams }: { searchParams: Promise<{ desde?: string }> }) {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Nuevo pedido</h1><p>Solo el administrador o un comercial cargan pedidos.</p><Link href="/pedidos">Volver a pedidos</Link></section></>;
  }
  const { desde } = await searchParams;
  const supabase = await crearClienteServidor();
  if (desde) return <DesdeCancelado id={desde} supabase={supabase} />;
  const [{ clientes, ubicaciones, productos }, { data: recientes }, { data: abiertos }, { data: aprobadas }] = await Promise.all([
    opcionesPedido(),
    // Último pedido de cada cliente: para sugerir producto, destino e Incoterm al elegirlo.
    supabase.from('pedidos').select('cliente_id, producto, destino_id, incoterm').neq('estado', 'cancelado')
      .order('creado_en', { ascending: false }).limit(300),
    // Pedidos abiertos: para avisar si ya hay uno del mismo cliente y producto (con su saldo sin programar).
    supabase.from('pedidos').select('id, codigo, cliente_id, producto, toneladas, envios:programa_envios(toneladas, estado)')
      .in('estado', ['borrador', 'confirmado', 'en_ejecucion']).is('cerrado_en', null).limit(500),
    // Cotizaciones aprobadas (logística no las ve: queda vacío). Se ofrecen las que aún no tienen pedido.
    completas((d, h) => supabase.from('cotizaciones')
      .select('id, anio, numero, version, cliente_id, incoterm, lugar_id, despacho_desde, despacho_hasta, pedido_id, lugar:ubicaciones!cotizaciones_lugar_id_fkey(nombre, ciudad, pais), lineas:cotizacion_lineas!cotizacion_lineas_cotizacion_id_fkey(orden, toneladas, presentacion, pedido_id, producto:productos(nombre))')
      .eq('estado', 'aprobada').order('anio', { ascending: false }).order('numero', { ascending: false }).order('id').range(d, h)),
  ]);
  type FilaCot = {
    id: string; anio: number | null; numero: number | null; version: number; cliente_id: string; incoterm: string; lugar_id: string | null;
    despacho_desde: string | null; despacho_hasta: string | null; pedido_id: string | null;
    lugar: { nombre: string; ciudad: string | null; pais: string } | null;
    lineas: { orden: number; toneladas: number; presentacion: string | null; pedido_id: string | null; producto: { nombre: string } | null }[];
  };
  const filas = (aprobadas ?? []) as unknown as FilaCot[];
  const idsPedido = [...new Set(filas.flatMap((c) => [c.pedido_id, ...c.lineas.map((l) => l.pedido_id)]).filter((x): x is string => !!x))];
  const { data: estados } = await completasDe(idsPedido, (grupo, d, h) => supabase.from('pedidos').select('id, estado').in('id', grupo).order('id').range(d, h));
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

/** El mismo formulario, con los datos del pedido cancelado. La fecha y el motivo se piden siempre. */
async function DesdeCancelado({ id, supabase }: { id: string; supabase: Awaited<ReturnType<typeof crearClienteServidor>> }) {
  const [{ clientes, ubicaciones, productos }, { data: p }, { data: datos, error }, { data: condiciones }] = await Promise.all([
    opcionesPedido(),
    supabase.from('pedidos').select('id, codigo, estado, cliente_id, orden_compra, producto, toneladas, destino_id, incoterm, notas, presentacion, motivo_cancelacion').eq('id', id).maybeSingle(),
    supabase.rpc('pedido_vinculos', { p_pedido: id }),
    supabase.from('condiciones_pedido').select('pedido_id').eq('pedido_id', id).maybeSingle(),
  ]);
  const v = leerVinculos(datos);
  if (!p || !v?.puede) {
    const reemplazo = v?.nuevos.find((n) => n.estado !== 'cancelado');
    return (
      <><AvisoLectura /><section className="tarjeta"><h1>Nuevo pedido</h1>
        <p>{!p ? 'No existe ese pedido o no tiene permiso para verlo.' : error ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
          : p.estado !== 'cancelado' ? `${p.codigo} no está cancelado: siga trabajando en ese pedido.`
          : reemplazo ? <>{p.codigo} ya tiene un pedido nuevo: <Link href={`/pedidos/${reemplazo.id}`}>{reemplazo.codigo}</Link>.</>
          : `Solo el administrador o el comercial del cliente crean un pedido a partir de ${p.codigo}.`}</p>
        <Link href={p ? `/pedidos/${p.id}` : '/pedidos'}>{p ? `Volver a ${p.codigo}` : 'Volver a pedidos'}</Link></section></>
    );
  }
  return (
    <>
    <AvisoLectura />
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href={`/pedidos/${p.id}`}>{p.codigo}</Link> › Pedido nuevo</p>
          <h1>Nuevo pedido a partir de {p.codigo}</h1>
          <p className="ayuda">El pedido cancelado no cambia. El nuevo se guarda como borrador y los dos quedan vinculados.</p>
        </div>
      </div>
      <FormularioPedido id={null} clientes={clientes} ubicaciones={ubicaciones} productos={productos} presentacionInicial={p.presentacion}
        inicial={{ cliente_id: p.cliente_id, orden_compra: p.orden_compra, producto: p.producto, toneladas: v.pendiente_t || undefined, destino_id: p.destino_id, incoterm: p.incoterm, notas: p.notas }}
        anterior={{ id: p.id, codigo: p.codigo, toneladas: Number(p.toneladas), pendiente: v.pendiente_t, cancelado: p.motivo_cancelacion, conCondiciones: !!condiciones, uid: randomUUID() }} />
    </div>
    </>
  );
}
