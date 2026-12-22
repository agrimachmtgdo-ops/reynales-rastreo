import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { monto } from '@/lib/tesoreria';
import { cantidad } from '@/lib/compras';
import { leerPorFacturar, recibidosPorMoneda, totalesVentas, type Anticipo } from '@/lib/ventas-libro';
import PestanasFinanzas from '../Pestanas';

export const dynamic = 'force-dynamic';

/** Finanzas › Ventas (F3): la deuda del cliente nace con la factura. Lo que falta facturar y los anticipos de clientes. */
export default async function PaginaVentas() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Ventas</h1><p>Los montos de Finanzas los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [pf, ant] = await Promise.all([supabase.rpc('fin_ventas_por_facturar'), supabase.rpc('fin_anticipos')]);
  if (pf.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Ventas</h1><div className="mensaje-error">{mensajeLectura('esta información', pf.error)}</div></section></>;
  }
  const filas = leerPorFacturar(pf.data);
  const totales = totalesVentas(filas);
  const anticipos = ((ant.data ?? []) as Anticipo[]).filter((a) => a.sentido === 'recibido').map((a) => ({ ...a, saldo: Number(a.saldo) }));
  const recibidos = recibidosPorMoneda(anticipos);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Finanzas · Ventas</p>
          <h1>Ventas por facturar y anticipos de clientes</h1>
          <p className="ayuda">El cliente nos debe desde que se le factura. Antes de la factura, lo pedido es venta por facturar y lo que ya pagó es un anticipo suyo.</p>
        </div>
        <Link className="boton" href="/cobranzas/facturas">Registrar facturas</Link>
      </div>
      <PestanasFinanzas activa="ventas" />

      <section className="cxp-tarjetas" aria-label="Resumen">
        {totales.map((t) => (
          <div key={`d-${t.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Despachado sin facturar ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span>
            <strong className={t.despachado > 0 ? 'cxp-cifra-oro' : undefined}>{monto(t.despachado, t.moneda)}</strong><span className="ayuda">a precio del pedido · conviene facturarlo</span></div>
        ))}
        {totales.map((t) => (
          <div key={`p-${t.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Pedido por facturar ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span>
            <strong>{monto(t.porFacturar, t.moneda)}</strong><span className="ayuda">{t.pedidos} pedido{t.pedidos === 1 ? '' : 's'} · todavía no es deuda</span></div>
        ))}
        {recibidos.map((r) => (
          <div key={`a-${r.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Anticipos de clientes ({r.moneda === 'USD' ? 'USD' : 'Bs'})</span>
            <strong>{monto(r.monto, r.moneda)}</strong><span className="ayuda">les debemos mercadería o factura</span></div>
        ))}
        {totales.length === 0 && recibidos.length === 0 && <div className="tarjeta cxp-cifra"><span className="ayuda">Por facturar</span><strong>Nada</strong><span className="ayuda">Todo lo vendido está facturado</span></div>}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Pedidos con algo por facturar · {filas.length}</h2></div>
        {filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Ningún pedido tiene cuotas sin factura.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Pedido</th><th>Cliente</th><th className="num">Despachado</th><th className="num">Despachado sin facturar</th><th className="num">Por facturar</th><th className="num">Cobrado por adelantado</th></tr></thead>
              <tbody>
                {filas.map((f) => (
                  <tr key={`${f.pedido_id}-${f.moneda}`}>
                    <td><Link href={`/pedidos/${f.pedido_id}`}>{f.codigo}</Link></td>
                    <td><Link href={`/finanzas/terceros/${f.tercero_id}`}>{f.cliente}</Link></td>
                    <td className="num">{cantidad(f.despachado_t)} de {cantidad(f.toneladas)} t</td>
                    <td className="num">{f.despachado_sin_facturar > 0 ? <strong>{monto(f.despachado_sin_facturar, f.moneda)}</strong> : '—'}</td>
                    <td className="num">{monto(f.por_facturar, f.moneda)}</td>
                    <td className="num">{f.cobrado_adelantado > 0 ? monto(f.cobrado_adelantado, f.moneda) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Anticipos de clientes · {anticipos.length}</h2></div>
        {anticipos.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Ningún cliente tiene pagado más de lo facturado.</p> : (
          <table className="teso-tabla">
            <tbody>
              {anticipos.map((a, i) => (
                <tr key={i}>
                  <td><Link href={a.ruta}>{a.tercero}</Link><div className="ayuda">{a.detalle}</div></td>
                  <td className="num">{monto(a.saldo, a.moneda)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
    </>
  );
}
