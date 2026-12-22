import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { hoyLaPaz, leerYoVentas, num } from '@/lib/erp';
import { CLASES_FACTURA, identificacion, porRegularizar, totalesFacturacion, type ClaseFactura, type FilaFactura, type PeriodoReportado, type VersionReporte } from '@/lib/facturacion';
import { Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import CamposIdentidad from '../../CamposIdentidad';
import { identificarFactura } from '../../acciones';
import CampoFecha from '../../CampoFecha';
import Comparar from './Comparar';
import Reportado from './Reportado';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/ventas/facturacion';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;

/** Comercial y Ventas › Control de facturación (F3, A24): nacionales, exportaciones y notas sin factura, con sus diferencias. */
export default async function PaginaFacturacion({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; clase?: string; version?: string; ok?: string; error?: string }> }) {
  const q = await searchParams;
  const hoy = hoyLaPaz();
  const desde = FECHA.test(q.desde ?? '') ? q.desde! : `${hoy.slice(0, 8)}01`;
  const hasta = FECHA.test(q.hasta ?? '') ? q.hasta! : hoy;
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: yoCrudo }, versiones, periodos] = await Promise.all([supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hasta }), supabase.rpc('erp_yo_ventas'),
    supabase.rpc('erp_facturacion_versiones', { p_desde: desde, p_hasta: hasta }), supabase.rpc('erp_facturacion_periodos')]);
  const yo = leerYoVentas(yoCrudo);
  const titulo = 'Control de facturación';
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={titulo} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={titulo} /></>;
  const filas = (data ?? []) as FilaFactura[];
  const totales = totalesFacturacion(filas);
  const pendientes = filas.filter(porRegularizar);
  const clase = q.clase && q.clase in CLASES_FACTURA ? (q.clase as ClaseFactura) : null;
  const lista = clase ? filas.filter((f) => f.clase === clase) : filas;
  const enlace = (c: string) => `${RUTA}?desde=${desde}&hasta=${hasta}${c ? `&clase=${c}` : ''}`;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={titulo} ayuda={`Del ${fechaCorta(desde)} al ${fechaCorta(hasta)}. Por fecha de emisión; sin factura, por fecha de venta.`}>
        <Link className="boton secundario erp-boton-link" href="/erp/cobros/por-facturar">Camiones por facturar</Link>
        {filas.length > 0 && <a className="boton secundario erp-boton-link" href={`${RUTA}/exportar?desde=${desde}&hasta=${hasta}`}>Excel</a>}
      </Encabezado>
      <Resultado ok={q.ok} error={q.error} />
      {error && <p className="erp-aviso error" role="alert">{mensajeError(error)}</p>}
      <form className="erp-filtros-cartera" action={RUTA} key={`${desde}${hasta}`}>
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} /><CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} />
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Totales por clase</h2></div>
        {totales.length === 0 ? <p className="erp-vacio">No hay ventas facturadas ni notas en el período.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Clase</th><th className="num">Documentos</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Notas de crédito</th></tr></thead>
            <tbody>{totales.map((t) => (
              <tr key={t.clase + t.moneda}><td><Link href={enlace(t.clase)}><strong>{CLASES_FACTURA[t.clase]}</strong></Link>{t.clase === 'nota_sin_factura' ? <span className="erp-secundario">Venta registrada, sin factura fiscal anotada</span> : null}</td>
                <td className="num">{t.documentos}</td><td className="num">{t.kg.toLocaleString('es-BO')}</td><td className="num"><strong>{monto(t.total, t.moneda)}</strong></td><td className="num">{t.acreditado > 0 ? monto(t.acreditado, t.moneda) : '—'}</td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
      {pendientes.length > 0 && (
        <p className="erp-aviso espera" role="status"><strong>{pendientes.length} {pendientes.length === 1 ? 'factura pendiente' : 'facturas pendientes'} de regularización.</strong> Sin fecha de emisión comprobada, el importe no entra en los totales. Anótela en la nota de venta: {pendientes.slice(0, 8).map((f, i) => <span key={f.id}>{i > 0 ? ', ' : ''}<Link href={`/erp/ventas-locales?id=${f.nota_id}`}>{f.documento}</Link></span>)}{pendientes.length > 8 ? ` y ${pendientes.length - 8} más` : ''}.</p>
      )}
      <Reportado filas={filas} versiones={(versiones.data ?? []) as VersionReporte[]} periodos={(periodos.data ?? []) as PeriodoReportado[]} version={Number(q.version) || null}
        puede={yo.factura} termino={hasta < hoy} enlace={enlace('')} ruta={RUTA} excel={`${RUTA}/exportar?desde=${desde}&hasta=${hasta}`} />
      <Comparar filas={filas} desde={desde} hasta={hasta} />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>{clase ? CLASES_FACTURA[clase] : 'Documentos'}</h2>{clase ? <Link href={enlace('')}>Ver todos</Link> : null}</div>
        {lista.length === 0 ? <p className="erp-vacio">Sin documentos.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Emisión</th><th>Venta</th><th>Clase</th><th>Documento</th><th>Factura</th><th>Cliente</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Saldo</th></tr></thead>
            <tbody>{lista.map((f) => (
              <tr key={f.id}><td>{f.emision ? fechaCorta(f.emision) : porRegularizar(f) ? <Chip tono="espera">Por regularizar</Chip> : '—'}</td><td>{fechaCorta(f.fecha_venta)}</td><td>{CLASES_FACTURA[f.clase]}{f.pedido ? <span className="erp-secundario">{f.pedido}</span> : null}</td>
                <td><Link href={f.nota_id ? `/erp/ventas-locales?id=${f.nota_id}` : `/erp/documento?tipo=factura&id=${f.id}`}><strong>{f.documento}</strong></Link>{f.estado === 'anulada' ? <Chip>Anulada</Chip> : null}</td>
                <td>{f.factura ?? <Chip tono="espera">Sin factura</Chip>}{identificacion(f) ? <span className="erp-secundario larga">{identificacion(f)}</span> : null}
                  {f.factura && f.estado === 'emitida' && yo.factura ? (
                    <details className="erp-desplegable"><summary>{identificacion(f) ? 'Corregir identificación' : 'Identificar'}</summary>
                      <form action={identificarFactura} className="erp-rejilla"><input type="hidden" name="id" value={f.id} /><input type="hidden" name="volver" value={enlace(clase ?? '')} />
                        <CamposIdentidad sucursal={f.sucursal} punto={f.punto_venta} autorizacion={f.autorizacion} />
                        {identificacion(f) ? <label className="erp-campo ancho">Motivo del cambio<input name="motivo" minLength={5} maxLength={300} /></label> : null}
                        <button className="boton boton-chico">Guardar</button></form>
                    </details>) : null}</td>
                <td>{f.cliente}{f.planta ? <span className="erp-secundario">{f.planta}</span> : null}{f.nit ? <span className="erp-secundario">NIT o CI {f.nit}</span> : null}</td><td className="num">{f.kg === null ? '—' : num(f.kg).toLocaleString('es-BO')}</td>
                <td className="num">{monto(num(f.total), f.moneda)}</td><td className="num">{f.saldo === null ? '—' : monto(num(f.saldo), f.moneda)}</td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
