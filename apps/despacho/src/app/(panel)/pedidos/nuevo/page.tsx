import Link from 'next/link';
import FormularioPedido from '@/componentes/FormularioPedido';
import { opcionesPedido, permisosPedidos } from '@/lib/pedidosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { PedidoAbierto } from '@/lib/nuevoPedido';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevoPedido() {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <section className="tarjeta"><h1>Nuevo pedido</h1><p>Solo el administrador o un comercial cargan pedidos.</p><Link href="/pedidos">Volver a pedidos</Link></section>;
  }
  const supabase = await crearClienteServidor();
  const [{ clientes, ubicaciones, productos }, { data: recientes }, { data: abiertos }] = await Promise.all([
    opcionesPedido(),
    // Último pedido de cada cliente: para sugerir producto, destino e Incoterm al elegirlo.
    supabase.from('pedidos').select('cliente_id, producto, destino_id, incoterm').neq('estado', 'cancelado')
      .order('creado_en', { ascending: false }).limit(300),
    // Pedidos abiertos: para avisar si ya hay uno del mismo cliente y producto (con su saldo sin programar).
    supabase.from('pedidos').select('id, codigo, cliente_id, producto, toneladas, envios:programa_envios(toneladas, estado)')
      .in('estado', ['borrador', 'confirmado', 'en_ejecucion']).is('cerrado_en', null).limit(500),
  ]);
  const ultimos: Record<string, { producto: string; destino_id: string; incoterm: string }> = {};
  for (const r of (recientes ?? []) as { cliente_id: string; producto: string; destino_id: string; incoterm: string }[]) {
    if (!ultimos[r.cliente_id]) ultimos[r.cliente_id] = { producto: r.producto, destino_id: r.destino_id, incoterm: r.incoterm };
  }
  return (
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
        : <FormularioPedido id={null} clientes={clientes} ubicaciones={ubicaciones} productos={productos} ultimos={ultimos} abiertos={(abiertos ?? []) as PedidoAbierto[]} />}
    </div>
  );
}
