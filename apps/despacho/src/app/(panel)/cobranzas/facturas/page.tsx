import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { cifra, monto, nombreMes, type Moneda } from '@/lib/cobranzas';
import { ESTADO_DOCUMENTO, leerLibro, NOMBRE_MOTIVO, rangoMes, sumaEnLibro, totalesLibro } from '@/lib/ventas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { resolverNota } from './acciones';

export const dynamic = 'force-dynamic';

interface PorFacturar {
  pedido_id: string; codigo: string; cliente_id: string; cliente: string; moneda: Moneda; por_facturar: number; cuotas: number;
  toneladas: number; despachado: number; estado: string;
}

/** ERP E4a (diseño «Ventas - E4 libro de ventas y notas de crédito»): libro mensual, notas por aprobar y despachado sin factura. */
export default async function PaginaLibroVentas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veCobranzas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Facturas y libro de ventas</h1><p>Lo ven administración, gerencia, tesorería y comercial (de sus clientes).</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const mes = sp.mes && rangoMes(sp.mes) ? sp.mes : hoy.slice(0, 7);
  const { desde, hasta } = rangoMes(mes)!;
  const [{ data: lib, error }, { data: pend }, { data: pf }] = await Promise.all([
    completas((d, h) => supabase.rpc('libro_ventas', { p_desde: desde, p_hasta: hasta }).order('fecha').order('tipo').order('numero').order('id').range(d, h)),
    supabase.from('ventas_documentos').select('id').eq('estado', 'por_aprobar').limit(1),
    supabase.rpc('ventas_por_facturar'),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Facturas y libro de ventas</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const filas = leerLibro(lib);
  const totales = totalesLibro(filas);
  // Las notas por aprobar pueden ser de otro mes: se buscan aparte.
  let porAprobar = filas.filter((d) => d.tipo === 'nota_credito' && d.estado === 'por_aprobar');
  if ((pend ?? []).length && !porAprobar.length) {
    const { data: todas } = await completas((d, h) => supabase.rpc('libro_ventas', { p_desde: '2000-01-01', p_hasta: hoy }).order('fecha').order('tipo').order('numero').order('id').range(d, h));
    porAprobar = leerLibro(todas).filter((d) => d.tipo === 'nota_credito' && d.estado === 'por_aprobar');
  }
  const sinFactura = ((pf ?? []) as PorFacturar[]).map((x) => ({ ...x, por_facturar: Number(x.por_facturar), despachado: Number(x.despachado), toneladas: Number(x.toneladas) }));
  const despachadoSinFactura = sinFactura.filter((x) => x.despachado > 0);
  const [a, m] = mes.split('-').map(Number);
  const mesAnterior = new Date(Date.UTC(a!, m! - 2, 1)).toISOString().slice(0, 7);
  const mesSiguiente = new Date(Date.UTC(a!, m!, 1)).toISOString().slice(0, 7);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-cobranzas pagina-ventas">
      <div className="cabecera-pagina cob-cabecera">
        <div>
          <p className="migas">Cobranzas · Facturas</p>
          <h1>Libro de ventas</h1>
          <p className="ayuda">Facturas y notas de crédito del mes por fecha del documento. Lo anulado, rechazado o por aprobar se ve, pero no suma.</p>
        </div>
        <div className="botones">
          <a className="boton secundario" href={`/cobranzas/facturas/exportar?mes=${mes}`}>Excel para el contador</a>
          <Link className="boton secundario" href="/cobranzas">Volver a Cobranzas</Link>
        </div>
      </div>
      <nav className="ven-mes" aria-label="Mes">
        <Link className="boton secundario boton-chico" href={`/cobranzas/facturas?mes=${mesAnterior}`}>← {nombreMes(mesAnterior)}</Link>
        <strong>{nombreMes(mes)}</strong>
        {mesSiguiente <= hoy.slice(0, 7) && <Link className="boton secundario boton-chico" href={`/cobranzas/facturas?mes=${mesSiguiente}`}>{nombreMes(mesSiguiente)} →</Link>}
      </nav>

      <section className="ven-cifras" aria-label="Totales del mes">
        {!totales.length && <div className="ven-cifra"><span>Ventas del mes</span><strong>Sin documentos</strong></div>}
        {totales.map((t) => (
          <div className="ven-cifra" key={t.moneda}>
            <span>Venta neta {t.moneda === 'USD' ? 'en dólares' : 'en bolivianos'}</span>
            <strong>{monto(t.neto, t.moneda)}</strong>
            <small>{t.facturas} factura{t.facturas === 1 ? '' : 's'} {monto(t.facturado, t.moneda)} − {t.cantidadNotas} nota{t.cantidadNotas === 1 ? '' : 's'} {monto(t.notas, t.moneda)}{t.moneda === 'USD' ? ` · Bs ${cifra(t.netoBs)}` : ''}</small>
          </div>
        ))}
      </section>

      {porAprobar.length > 0 && (
        <section className="tarjeta ven-por-aprobar" aria-labelledby="titulo-nc">
          <h2 id="titulo-nc">Notas de crédito por aprobar ({porAprobar.length})</h2>
          {!permisos.apruebaCobranzas && <p className="ayuda">Las aprueba gerencia (otra persona que quien la registró).</p>}
          <ul>
            {porAprobar.map((d) => (
              <li key={d.id}>
                <div>
                  <strong>NC {d.numero} · {monto(d.monto, d.moneda)}</strong>
                  <small>{d.cliente} · factura {d.factura_numero ?? ''} · {d.motivo ? NOMBRE_MOTIVO[d.motivo] : ''} · {formatoFecha(d.fecha)}{d.nota ? ` · ${d.nota}` : ''}</small>
                </div>
                {permisos.apruebaCobranzas && (
                  <div className="botones">
                    <FormularioAccion accion={resolverNota.bind(null, d.id, true)} boton="Aprobar" claseBoton="boton boton-chico"
                      confirmar={`¿Aprobar la nota de crédito ${d.numero}? Baja la deuda de la factura ${d.factura_numero ?? ''} en ${monto(d.monto, d.moneda)}; si ya estaba pagada, queda a favor del cliente.`}>
                      <input type="hidden" name="nota" value="" />
                    </FormularioAccion>
                    <FormularioAccion accion={resolverNota.bind(null, d.id, false)} boton="Rechazar" claseBoton="boton boton-chico secundario" campoMotivo="nota"
                      confirmar={{ titulo: `¿Rechazar la nota de crédito ${d.numero}?`, texto: 'La deuda de la factura no cambia.', accion: 'Sí, rechazar', motivo: { etiqueta: 'Motivo del rechazo', minimo: 5 } }}>
                      <span />
                    </FormularioAccion>
                  </div>
                )}
              </li>
            ))}
          </ul>
        </section>
      )}

      <section className="tarjeta">
        <h2>Documentos de {nombreMes(mes)}</h2>
        {!filas.length ? <p className="ayuda">No hay facturas ni notas de crédito con fecha en este mes.</p> : (
          <div className="tabla-envoltorio">
            <table className="tabla ven-tabla">
              <thead><tr><th>Fecha</th><th>Documento</th><th>Cliente · pedido</th><th>DEX</th><th className="num">Monto</th><th className="num">T/C</th><th className="num">Bs</th><th>Estado</th></tr></thead>
              <tbody>
                {filas.map((d) => {
                  const est = ESTADO_DOCUMENTO[d.estado];
                  const signo = d.tipo === 'nota_credito' ? '−' : '';
                  return (
                    <tr key={d.id} className={sumaEnLibro(d) ? undefined : 'ven-apagada'}>
                      <td>{formatoFecha(d.fecha)}</td>
                      <td><strong>{d.tipo === 'factura' ? 'Factura' : 'NC'} {d.numero}</strong>{d.tipo === 'nota_credito' && <small>De la factura {d.factura_numero ?? ''}</small>}</td>
                      <td>{d.cliente}{d.pedido_id ? <small><Link href={`/cobranzas/facturas/pedido/${d.pedido_id}`}>{d.pedido_codigo}</Link></small> : <small>Sin pedido</small>}</td>
                      <td>{d.dex_numero ?? (d.tipo === 'factura' ? '—' : '')}</td>
                      <td className="num">{signo}{monto(d.monto, d.moneda)}</td>
                      <td className="num">{d.moneda === 'USD' ? cifra(d.tc, 2) : ''}</td>
                      <td className="num">{signo}{cifra(d.monto_bs)}</td>
                      <td><span className={`ven-estado ven-${est.tono}`}>{est.texto}</span></td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="tarjeta">
        <h2>Despachado sin factura ({despachadoSinFactura.length})</h2>
        <p className="ayuda">Pedidos con carga ya despachada y cuotas aún sin factura. Lo que no tiene factura no vence.</p>
        {!sinFactura.length ? <p className="ayuda">Todas las cuotas de los pedidos tienen factura.</p> : (
          <div className="tabla-envoltorio">
            <table className="tabla ven-tabla">
              <thead><tr><th>Pedido</th><th>Cliente</th><th className="num">Despachado</th><th className="num">Falta facturar</th><th /></tr></thead>
              <tbody>
                {sinFactura.map((x) => (
                  <tr key={x.pedido_id} className={x.despachado > 0 ? 'ven-alerta' : undefined}>
                    <td><strong>{x.codigo}</strong></td>
                    <td>{x.cliente}</td>
                    <td className="num">{x.despachado.toLocaleString('es-BO')} de {x.toneladas.toLocaleString('es-BO')} t</td>
                    <td className="num">{monto(x.por_facturar, x.moneda)}</td>
                    <td><Link className="boton boton-chico secundario" href={`/cobranzas/facturas/pedido/${x.pedido_id}`}>Facturar</Link></td>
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
