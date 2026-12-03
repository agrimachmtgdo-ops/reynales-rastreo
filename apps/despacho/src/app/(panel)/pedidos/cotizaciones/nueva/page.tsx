import Link from 'next/link';
import FormularioCotizacion from '@/componentes/FormularioCotizacion';
import { opcionesCotizacion } from '@/lib/cotizacionesServidor';
import { permisosPedidos } from '@/lib/pedidosServidor';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevaCotizacion() {
  const { puedeCargar } = await permisosPedidos();
  if (!puedeCargar) {
    return <section className="tarjeta"><h1>Nueva cotización</h1><p>Solo el administrador o un comercial cotizan.</p><Link href="/pedidos/cotizaciones">Volver</Link></section>;
  }
  const o = await opcionesCotizacion();
  return (
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link></p>
          <h1>Nueva cotización</h1>
          <p className="ayuda">Al emitirla recibe el número de proforma {o.siguienteNumero} y queda válida {o.validez === 1 ? '1 día hábil' : `${o.validez} días hábiles`}.</p>
        </div>
      </div>
      {o.clientes.length === 0
        ? <section className="tarjeta"><p>No tiene clientes disponibles. Pida al administrador que le asigne clientes en Catálogos → Clientes.</p></section>
        : <FormularioCotizacion id={null} {...o} />}
    </div>
  );
}
