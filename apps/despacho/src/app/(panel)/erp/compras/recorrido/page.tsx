import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS, hoyLaPaz, kilos, num, type Moneda } from '@/lib/erp';
import { avisosCompra, filtrarRecorrido, FILTROS_RECORRIDO, TIPOS_OBLIGACION, totalesRecorrido, type Obligacion } from '@/lib/recorridoCompras';
import { ComoFunciona, Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import CampoFecha from '../../CampoFecha';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/compras/recorrido';
const TITULO = 'Compras hasta el pago';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;

/** Compras y Acopio › Compras hasta el pago (F4): cada obligación con lo recibido, su deuda, anticipos, pagos y saldo. */
export default async function PaginaRecorrido({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; q?: string; tipo?: string; estado?: string }> }) {
  const q = await searchParams;
  const hoy = hoyLaPaz();
  const desde = FECHA.test(q.desde ?? '') ? q.desde! : `${hoy.slice(0, 8)}01`;
  const hasta = FECHA.test(q.hasta ?? '') ? q.hasta! : hoy;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_compras_recorrido', { p_desde: desde, p_hasta: hasta });
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const todas = (data ?? []) as Obligacion[];
  const filas = filtrarRecorrido(todas, q);
  const t = totalesRecorrido(filas);
  const dinero = (k: 'deuda' | 'anticipos' | 'pagado' | 'saldo') => (Object.entries(t.porMoneda) as [Moneda, Record<typeof k, number>][]).filter(([, v]) => v[k] !== 0).map(([m, v]) => monto(v[k], m)).join(' · ') || '—';
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda={`Del ${fechaCorta(desde)} al ${fechaCorta(hasta)}, más todo lo que sigue abierto.`}>
        <Link className="boton secundario erp-boton-link" href="/erp/compras">Compras y órdenes</Link>
        <Link className="boton secundario erp-boton-link" href="/erp/compras/documentos">Documentos de proveedores</Link>
        <Link className="boton secundario erp-boton-link" href="/erp/soya">Soya por lote</Link>
      </Encabezado>
      <ComoFunciona>
        <p>La deuda nace al aprobar el precio de la soya, al recibir una compra o al aprobar una liquidación. La factura que llega después la respalda, no la crea; una sola factura puede distribuirse entre varias compras.</p>
        <p>La soya sin precio se cuenta en kilos. Un precio de referencia es una estimación y no entra en la deuda.</p>
      </ComoFunciona>
      {error && <p className="erp-aviso error" role="alert">{mensajeError(error)}</p>}
      <section className="erp-cifras" aria-label="Totales de la lista">
        <div className="erp-cifra"><span>Soya recibida</span><strong>{kilos(t.recibido)}</strong></div>
        <div className="erp-cifra"><span>Soya sin precio aprobado</span><strong>{kilos(t.pendiente)}</strong><small>Valor sin determinar</small></div>
        <div className="erp-cifra"><span>Deuda reconocida</span><strong>{dinero('deuda')}</strong></div>
        <div className="erp-cifra"><span>Pagado</span><strong>{dinero('pagado')}</strong><small>Anticipos: {dinero('anticipos')}</small></div>
        <div className="erp-cifra"><span>Saldo por pagar</span><strong>{dinero('saldo')}</strong></div>
      </section>
      <form className="erp-filtros-cartera" action={RUTA} role="search" key={JSON.stringify(q)}>
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Documento, proveedor o factura" aria-label="Documento, proveedor o factura" />
        <label>Compra<select name="tipo" defaultValue={q.tipo ?? ''}><option value="">Todas</option>{Object.entries(TIPOS_OBLIGACION).map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <label>Situación<select name="estado" defaultValue={q.estado ?? ''}>{FILTROS_RECORRIDO.map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} /><CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} />
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay compras con ese filtro.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Documento y proveedor</th><th className="num">Recibido</th><th className="num">Deuda</th><th className="num">Pagado</th><th className="num">Saldo</th><th>Por resolver</th></tr></thead>
            <tbody>{filas.map((o) => {
              const a = avisosCompra(o, hoy, monto);
              const m = o.moneda;
              const cifra = (v: number) => (m && v !== 0 ? monto(v, m) : '—');
              return (
                <tr key={o.tipo + o.id}>
                  <td><Link href={`/erp/documento?tipo=${o.tipo}&id=${o.id}`}><strong>{o.documento}</strong></Link> · <Link href={`/erp/terceros/${o.tercero_id}`}>{o.tercero}</Link><span className="erp-secundario">{fechaCorta(o.fecha)} · {o.detalle}</span>{o.docs_numeros ?? o.factura_recepcion ? <span className="erp-secundario">Respaldo: {o.docs_numeros ?? o.factura_recepcion}</span> : null}</td>
                  <td className="num">{o.recibido_kg === null ? '—' : kilos(num(o.recibido_kg))}{num(o.descuento_kg) > 0 ? <span className="erp-secundario">Calidad −{kilos(num(o.descuento_kg))}</span> : null}
                    {num(o.pendiente_kg) > 0 ? <span className="erp-secundario">Sin precio {kilos(num(o.pendiente_kg))}</span> : null}{o.estimado && o.ref_moneda ? <span className="erp-secundario">Estimado {monto(num(o.estimado), o.ref_moneda)}</span> : null}</td>
                  <td className="num">{o.deuda === null ? (m && o.importe ? <span className="erp-secundario">Por {monto(num(o.importe), m)}: {(ESTADOS[o.estado] ?? o.estado).toLowerCase()}</span> : 'Sin determinar') : m && monto(num(o.deuda), m)}</td>
                  <td className="num">{cifra(num(o.pagado))}{m && num(o.anticipos) > 0 ? <span className="erp-secundario">Anticipo {monto(num(o.anticipos), m)}</span> : null}</td><td className="num"><strong>{o.deuda === null ? '—' : m && monto(num(o.saldo), m)}</strong></td>
                  <td>{a.length === 0 ? '—' : <Chip tono={a[0]!.grave ? 'error' : 'espera'}>{a[0]!.texto}</Chip>}{a.length > 1 ? <span className="erp-secundario">{a.slice(1).map((x) => x.texto).join(' · ')}</span> : null}</td>
                </tr>
              );
            })}</tbody>
            <tfoot><tr><td colSpan={6}>{filas.length} de {todas.length} obligaciones</td></tr></tfoot>
          </table></div>
        )}
      </section>
    </>
  );
}
