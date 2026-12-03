import Link from 'next/link';
import { notFound } from 'next/navigation';
import FormularioCotizacion from '@/componentes/FormularioCotizacion';
import { opcionesCotizacion } from '@/lib/cotizacionesServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { codigoCotizacion, type Cotizacion, type Descuento } from '@/lib/cotizaciones';

export const dynamic = 'force-dynamic';

export default async function PaginaEditarCotizacion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [{ data }, { data: desc }, o] = await Promise.all([
    supabase.from('cotizaciones').select('*').eq('id', id).maybeSingle(),
    supabase.from('cotizacion_descuentos').select('concepto, tipo, valor').eq('cotizacion_id', id).order('orden'),
    opcionesCotizacion(),
  ]);
  const c = data as Cotizacion | null;
  if (!c) notFound();
  const codigo = codigoCotizacion(c, false);
  if (c.estado !== 'borrador') {
    return (
      <section className="tarjeta"><h1>Cotización {codigo ?? ''}</h1>
        <p>Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión desde su ficha.</p>
        <Link href={`/pedidos/cotizaciones/${id}`}>Volver a la cotización</Link>
      </section>
    );
  }
  // Si el cliente ya no está entre los propios (por ejemplo, otro comercial), se muestra igual para no perderlo.
  const clientes = o.clientes.some((x) => x.id === c.cliente_id) ? o.clientes
    : [...o.clientes, { id: c.cliente_id, nombre: (await supabase.from('clientes').select('razon_social').eq('id', c.cliente_id).maybeSingle()).data?.razon_social ?? 'Cliente' }];
  return (
    <div className="pagina-formulario-pedido">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link> › <Link href={`/pedidos/cotizaciones/${id}`}>{codigo ? `Proforma ${codigo}` : 'Borrador'}</Link></p>
          <h1>{codigo ? `Proforma ${codigo} · versión ${c.version}` : 'Cotización en borrador'}</h1>
          <p className="ayuda">{codigo ? `Al emitirla conserva el número ${codigo} y reemplaza a la versión ${c.version - 1}.` : `Al emitirla recibe el número ${o.siguienteNumero}.`}</p>
        </div>
      </div>
      <FormularioCotizacion id={id} {...o} clientes={clientes} numeroAnterior={codigo}
        inicial={{ ...c, toneladas: Number(c.toneladas), precio_base: Number(c.precio_base), tolerancia_pct: c.tolerancia_pct != null ? Number(c.tolerancia_pct) : null,
          anticipo_pct: c.anticipo_pct != null ? Number(c.anticipo_pct) : null, recargo_pct_semana: c.recargo_pct_semana != null ? Number(c.recargo_pct_semana) : null,
          recargo_tope_pct: c.recargo_tope_pct != null ? Number(c.recargo_tope_pct) : null }}
        descuentosIniciales={((desc ?? []) as Descuento[]).map((x) => ({ ...x, valor: Number(x.valor) }))} />
    </div>
  );
}
