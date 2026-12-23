import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { nombrePais } from '@/lib/paises';
import { importe, kilos } from '@/lib/gd/textos';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { quienSoy } from '../datos';

export const dynamic = 'force-dynamic';
type Producto = { producto_id: string; producto: string; kg: number; kg_sin_comprobar: number; facturas: number; importes: Record<string, number> };
type Bloque = { facturas: number; sin_comprobar: number; productos: Producto[]; gastos: Record<string, number>; paises: { pais: string | null; kg: number }[] | null };
type Ventas = {
  nacional: Bloque; exportacion: Bloque; utilizacion: { producto_id: string; producto: string; nacional_kg: number; exportacion_kg: number; total_kg: number }[];
  pendientes: { factura_id: string; numero: string | null; fecha: string | null; expediente_id: string; codigo: string; moneda: string | null; total: number | null; motivos: string[] }[];
};
const montos = (x: Record<string, number>) => Object.entries(x).filter(([, v]) => Number(v)).map(([m, v]) => importe(v, m)).join(' + ') || '—';

/** Lo facturado según las facturas del SIN: ventas nacionales por un lado y exportaciones por otro. Nunca se suman en una sola venta. */
export default async function PaginaVentas({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; planta?: string }> }) {
  const [q, yo] = await Promise.all([searchParams, quienSoy()]);
  if (!yo.ve_todo) redirect('/expedientes');
  const fecha = (x?: string) => (/^\d{4}-\d{2}-\d{2}$/.test(x ?? '') ? x! : null); const hoy = hoyLaPaz();
  const desde = fecha(q.desde) ?? `${hoy.slice(0, 4)}-01-01`; const hasta = fecha(q.hasta) ?? hoy; const planta = yo.plantas.some((p) => p.id === q.planta) ? q.planta! : '';
  const { data, error } = await (await crearClienteServidor()).rpc('gd_ventas_facturadas', { p_desde: desde, p_hasta: hasta, p_unidad: planta || null });
  const v = data as Ventas | null;
  const bloque = (titulo: string, b: Bloque, vacio: string) => (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2><span>{b.facturas === 1 ? '1 factura' : `${b.facturas} facturas`}</span></div>
      {b.productos.length === 0 ? <p className="erp-vacio">{vacio}</p> : (
        <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
          <thead><tr><th>Producto</th><th className="num">Kilos</th><th className="num">Importe de la mercadería</th></tr></thead>
          <tbody>{b.productos.map((p) => <tr key={p.producto_id}><td><strong>{p.producto}</strong></td><td className="num" data-t="Kilos">{kilos(p.kg)}</td><td className="num" data-t="Importe">{montos(p.importes)}</td></tr>)}</tbody></table></div>)}
      {b.paises?.length ? <p className="gd-pie">Por destino: {b.paises.map((p) => `${p.pais ? nombrePais(p.pais) : 'sin destino'} ${kilos(p.kg)}`).join(' · ')}</p> : null}
      {Object.values(b.gastos).some(Number) ? <p className="gd-pie">Fletes y gastos aparte: {montos(b.gastos)}</p> : null}
      {b.sin_comprobar ? <p className="gd-pie gd-alerta">{b.sin_comprobar === 1 ? '1 factura todavía no está comprobada' : `${b.sin_comprobar} facturas todavía no están comprobadas`} ante el SIN.</p> : null}
    </section>);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Ventas facturadas" ayuda="Según las facturas del SIN de los expedientes, por fecha de emisión. No cambia Finanzas ni inventario." />
      <form className="erp-tarjeta gd-periodo" key={`${desde}${hasta}${planta}`}>
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} /><CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} />
        {yo.plantas.length > 1 ? <label className="erp-campo">Planta<select name="planta" defaultValue={planta}><option value="">Todas</option>{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label> : null}
        <button className="boton">Ver</button>
      </form>
      {error || !v ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudieron leer las ventas.')}</p> : <>
        <div className="gd-dos">
          {bloque('Ventas nacionales', v.nacional, 'Sin ventas nacionales que contar en este período.')}
          {bloque('Exportaciones', v.exportacion, 'Sin exportaciones que contar en este período.')}
        </div>
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Kilos para la utilización</h2></div>
          {v.utilizacion.length === 0 ? <p className="erp-vacio">Todavía no hay kilos que mostrar.</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
              <thead><tr><th>Producto</th><th className="num">Mercado nacional</th><th className="num">Exportación</th><th className="num">Total</th></tr></thead>
              <tbody>{v.utilizacion.map((p) => <tr key={p.producto_id}><td><strong>{p.producto}</strong></td><td className="num" data-t="Mercado nacional">{kilos(p.nacional_kg)}</td><td className="num" data-t="Exportación">{kilos(p.exportacion_kg)}</td><td className="num" data-t="Total"><strong>{kilos(p.total_kg)}</strong></td></tr>)}</tbody></table></div>)}
          <p className="gd-pie">Las exportaciones cuentan aquí, no como venta nacional. Es la base para el informe CAIPJ; el porcentaje de utilización se calculará cuando se confirme su fórmula.</p>
        </section>
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Facturas que todavía no se cuentan</h2><span>{v.pendientes.length || ''}</span></div>
          {v.pendientes.length === 0 ? <p className="erp-vacio">Todas las facturas del período se cuentan.</p> : (
            <ul className="gd-lista">{v.pendientes.map((p) => (
              <li key={p.factura_id}><span className="gd-texto"><Link href={`/expedientes/${p.expediente_id}?ver=facturas`}><strong>Factura {p.numero ?? 'sin número'}</strong></Link> · {p.codigo} · {p.fecha ? fechaBo(p.fecha) : 'sin fecha'}<br /><small>{p.motivos.join(' · ')}</small></span><span>{importe(p.total, p.moneda)}</span></li>))}</ul>)}
        </section></>}
    </>
  );
}
