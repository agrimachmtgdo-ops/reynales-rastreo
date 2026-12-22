import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { hoyLaPaz, num } from '@/lib/erp';
import { CLASES_FACTURA, totalesFacturacion, type ClaseFactura, type FilaFactura } from '@/lib/facturacion';
import { Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import CampoFecha from '../../CampoFecha';
import Comparar from './Comparar';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/ventas/facturacion';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;

/** Comercial y Ventas › Control de facturación (F3, A24): nacionales, exportaciones y notas sin factura, con sus diferencias. */
export default async function PaginaFacturacion({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; clase?: string }> }) {
  const q = await searchParams;
  const hoy = hoyLaPaz();
  const desde = FECHA.test(q.desde ?? '') ? q.desde! : `${hoy.slice(0, 8)}01`;
  const hasta = FECHA.test(q.hasta ?? '') ? q.hasta! : hoy;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hasta });
  const titulo = 'Control de facturación';
  if (error?.code === 'PGRST202') return <><AvisoLectura /><FaltaMigracion error={error} titulo={titulo} /></>;
  if (error?.code === '42501') return <><AvisoLectura /><SinAcceso titulo={titulo} /></>;
  const filas = (data ?? []) as FilaFactura[];
  const totales = totalesFacturacion(filas);
  const clase = q.clase && q.clase in CLASES_FACTURA ? (q.clase as ClaseFactura) : null;
  const lista = clase ? filas.filter((f) => f.clase === clase) : filas;
  const enlace = (c: string) => `${RUTA}?desde=${desde}&hasta=${hasta}${c ? `&clase=${c}` : ''}`;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={titulo} ayuda={`Del ${fechaCorta(desde)} al ${fechaCorta(hasta)}. Los saldos iniciales no entran: no son ventas del período.`}>
        <Link className="boton secundario erp-boton-link" href="/erp/cobros/por-facturar">Camiones por facturar</Link>
        {filas.length > 0 && <a className="boton secundario erp-boton-link" href={`${RUTA}/exportar?desde=${desde}&hasta=${hasta}`}>Excel</a>}
      </Encabezado>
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
      <Comparar filas={filas} />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>{clase ? CLASES_FACTURA[clase] : 'Documentos'}</h2>{clase ? <Link href={enlace('')}>Ver todos</Link> : null}</div>
        {lista.length === 0 ? <p className="erp-vacio">Sin documentos.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Clase</th><th>Documento</th><th>Factura</th><th>Cliente</th><th className="num">Kilos</th><th className="num">Total</th><th className="num">Saldo</th></tr></thead>
            <tbody>{lista.map((f) => (
              <tr key={f.id}><td>{fechaCorta(f.fecha)}</td><td>{CLASES_FACTURA[f.clase]}{f.pedido ? <span className="erp-secundario">{f.pedido}</span> : null}</td>
                <td><Link href={f.nota_id ? `/erp/ventas-locales?id=${f.nota_id}` : `/erp/documento?tipo=factura&id=${f.id}`}><strong>{f.documento}</strong></Link>{f.estado === 'anulada' ? <Chip>Anulada</Chip> : null}</td>
                <td>{f.factura ?? <Chip tono="espera">Sin factura</Chip>}{f.nota_id && f.factura_fecha ? <span className="erp-secundario">{fechaCorta(f.factura_fecha)}</span> : null}</td>
                <td>{f.cliente}{f.nit ? <span className="erp-secundario">NIT o CI {f.nit}</span> : null}</td><td className="num">{f.kg === null ? '—' : num(f.kg).toLocaleString('es-BO')}</td>
                <td className="num">{monto(num(f.total), f.moneda)}</td><td className="num">{f.saldo === null ? '—' : monto(num(f.saldo), f.moneda)}</td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
