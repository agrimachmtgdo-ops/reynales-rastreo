import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { AVANCE, CATEGORIAS, ESTADO_OC, UNIDADES, cantidad, leerOrdenes, leerSinFacturar, sinFacturarPorMoneda, type EstadoOc } from '@/lib/compras';
import PestanasFinanzas from '../Pestanas';

export const dynamic = 'force-dynamic';

const FILTROS: { clave: EstadoOc | 'todas'; texto: string }[] = [
  { clave: 'aprobada', texto: 'Abiertas' }, { clave: 'por_firmar', texto: 'Por firmar' },
  { clave: 'cerrada', texto: 'Cerradas' }, { clave: 'anulada', texto: 'Anuladas' }, { clave: 'todas', texto: 'Todas' },
];

/** Finanzas › Compras (F2): órdenes de compra, su avance y lo recibido sin factura. */
export default async function PaginaCompras({ searchParams }: { searchParams: Promise<{ estado?: string }> }) {
  const { estado: e } = await searchParams;
  const filtro = FILTROS.some((f) => f.clave === e) ? (e as EstadoOc | 'todas') : 'aprobada';
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Compras</h1><p>Las compras las ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [ord, sin] = await Promise.all([supabase.rpc('fin_ordenes_compra', { p_estado: null }), supabase.rpc('fin_recibido_sin_facturar')]);
  if (ord.error) return <><AvisoLectura /><section className="tarjeta"><h1>Compras</h1><div className="mensaje-error">{mensajeLectura('esta información', ord.error)}</div></section></>;
  const todas = leerOrdenes(ord.data);
  const ordenes = filtro === 'todas' ? todas : todas.filter((o) => o.estado === filtro);
  const sinFacturar = leerSinFacturar(sin.data);
  const cuenta = (c: EstadoOc | 'todas') => (c === 'todas' ? todas.length : todas.filter((o) => o.estado === c).length);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Finanzas · Compras</p>
          <h1>Órdenes de compra</h1>
          <p className="ayuda">Soya, aditivos, sacos, insumos y repuestos: se pide con orden, se recibe y la factura se coteja con las dos. Los servicios siguen por Por pagar.</p>
        </div>
        <Link className="boton" href="/finanzas/compras/nueva">Nueva orden de compra</Link>
      </div>
      <PestanasFinanzas activa="compras" />

      <section className="cxp-tarjetas" aria-label="Resumen">
        <div className="tarjeta cxp-cifra"><span className="ayuda">Por firmar</span><strong>{cuenta('por_firmar')}</strong><span className="ayuda">órdenes esperan firma</span></div>
        <div className="tarjeta cxp-cifra"><span className="ayuda">Abiertas</span><strong>{cuenta('aprobada')}</strong><span className="ayuda">aprobadas, por recibir o facturar</span></div>
        {sinFacturarPorMoneda(sinFacturar).map((s) => (
          <div key={s.moneda} className="tarjeta cxp-cifra"><span className="ayuda">Recibido sin factura ({s.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong className="cxp-cifra-oro">{monto(s.monto, s.moneda)}</strong><span className="ayuda">a precio de la orden</span></div>
        ))}
      </section>

      <div className="teso-filtros">
        <nav className="segmento-estado" aria-label="Estado">
          {FILTROS.map((f) => (
            <Link key={f.clave} href={`/finanzas/compras${f.clave === 'aprobada' ? '' : `?estado=${f.clave}`}`} aria-current={filtro === f.clave ? 'page' : undefined} className={filtro === f.clave ? 'activo' : undefined}>{f.texto} <small>{cuenta(f.clave)}</small></Link>
          ))}
        </nav>
      </div>

      <section className="tarjeta teso-tabla-tarjeta">
        {ordenes.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay órdenes en esta lista.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Orden</th><th>Proveedor</th><th>Qué</th><th className="num">Total</th><th className="num">Recibido</th><th className="num">Facturado</th><th>Estado</th></tr></thead>
              <tbody>
                {ordenes.map((o) => (
                  <tr key={o.id}>
                    <td><Link href={`/finanzas/compras/${o.id}`}><strong>{o.numero}</strong></Link><div className="ayuda">{fechaCorta(o.fecha)}</div></td>
                    <td><Link href={`/finanzas/terceros/${o.tercero_id}`}>{o.proveedor}</Link></td>
                    <td>{CATEGORIAS[o.categoria] ?? o.categoria}</td>
                    <td className="num">{monto(o.total, o.moneda)}</td>
                    <td className="num">{monto(o.recibido_monto, o.moneda)}</td>
                    <td className="num">{monto(o.facturado_monto, o.moneda)}</td>
                    <td>
                      <span className="teso-chip">{ESTADO_OC[o.estado]}</span>
                      {o.estado === 'por_firmar' && <div className="ayuda">{o.firmas} de {o.firmas_requeridas} firmas</div>}
                      {o.estado === 'aprobada' && <div className="ayuda">{AVANCE[o.avance]}</div>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="tarjeta teso-tabla-tarjeta">
        <div className="teso-tabla-cabeza"><h2>Recibido sin factura</h2><span className="ayuda">Mercadería que entró y el proveedor todavía no facturó</span></div>
        {sinFacturar.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todo lo recibido ya está facturado.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Orden</th><th>Proveedor</th><th>Qué</th><th className="num">Falta facturar</th><th className="num">Monto</th><th>Desde</th></tr></thead>
              <tbody>
                {sinFacturar.map((s, i) => (
                  <tr key={i}>
                    <td><Link href={`/finanzas/compras/${s.orden_id}`}>{s.numero}</Link></td>
                    <td>{s.proveedor}</td>
                    <td>{s.linea}</td>
                    <td className="num">{cantidad(s.pendiente)} {UNIDADES[s.unidad] ?? s.unidad}</td>
                    <td className="num">{monto(s.monto, s.moneda)}</td>
                    <td>{s.desde ? fechaCorta(s.desde) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
    </>
  );
}
