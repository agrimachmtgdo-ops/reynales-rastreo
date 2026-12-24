import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { nombrePais } from '@/lib/paises';
import { CLASE, type Clase } from '@/lib/gd/catalogo/productos';
import { importe, kilos } from '@/lib/gd/textos';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { quienSoy } from '../datos';

export const dynamic = 'force-dynamic';
type Montos = Record<string, number>;
type Lado = { kg: number; importes: Montos; facturas: number };
type Bloque = { confirmadas: number; pendientes_sin: number; productos: { producto_id: string; producto: string; confirmado: Lado; pendiente: Lado }[]; gastos: { confirmado: Montos; pendiente: Montos }; paises: { pais: string | null; confirmado_kg: number; pendiente_kg: number }[] | null };
type Kilos = { confirmado_kg: number; pendiente_kg: number };
type Ventas = {
  nacional: Bloque; exportacion: Bloque; provisional: boolean; utilizacion: { producto_id: string; producto: string; nacional: Kilos; exportacion: Kilos }[];
  pendientes: { factura_id: string; numero: string | null; fecha: string | null; expediente_id: string; codigo: string; moneda: string | null; total: number | null; motivos: string[] }[];
};
type PorClase = { clases: { mercado: string; clase: Clase; moneda: string; importe: number; kg_vendidos: number | null; kg_procesados: number | null; renglones: number }[]; corregidos: number; sin_respaldo: number; sin_clase: number };
const montos = (x: Montos) => Object.entries(x).filter(([, v]) => Number(v)).map(([m, v]) => importe(v, m)).join(' + ') || '—';
const kg = (n: number) => (Number(n) ? kilos(n) : '—');
const facturas = (n: number) => (n === 1 ? '1 factura' : `${n} facturas`);

/** Lo facturado según las facturas del SIN. Lo nacional y lo exportado nunca se suman, y lo confirmado ante el SIN va aparte de lo pendiente. */
export default async function PaginaVentas({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; planta?: string }> }) {
  const [q, yo] = await Promise.all([searchParams, quienSoy()]);
  if (!yo.ve_todo) redirect('/expedientes');
  const fecha = (x?: string) => (/^\d{4}-\d{2}-\d{2}$/.test(x ?? '') ? x! : null); const hoy = hoyLaPaz();
  const desde = fecha(q.desde) ?? `${hoy.slice(0, 4)}-01-01`; const hasta = fecha(q.hasta) ?? hoy; const planta = yo.plantas.some((p) => p.id === q.planta) ? q.planta! : '';
  const supabase = await crearClienteServidor(); const p = { p_desde: desde, p_hasta: hasta, p_unidad: planta || null };
  const [{ data, error }, { data: clases }] = await Promise.all([supabase.rpc('gd_ventas_facturadas', p), supabase.rpc('gd_ventas_por_clase', p)]); const k = clases as PorClase | null;
  const v = data as Ventas | null;
  const tabla = (b: Bloque, k: 'confirmado' | 'pendiente') => {
    const filas = b.productos.filter((p) => p[k].facturas);
    return filas.length === 0 ? null : (
      <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
        <thead><tr><th>Producto</th><th className="num">Kilos</th><th className="num">Importe de la mercadería</th></tr></thead>
        <tbody>{filas.map((p) => <tr key={p.producto_id}><td><strong>{p.producto}</strong></td><td className="num" data-t="Kilos">{kg(p[k].kg)}</td><td className="num" data-t="Importe">{montos(p[k].importes)}</td></tr>)}</tbody></table></div>);
  };
  const pie = (b: Bloque, k: 'confirmado' | 'pendiente') => {
    const paises = (b.paises ?? []).filter((p) => Number(p[`${k}_kg`]));
    return <>{paises.length ? <p className="gd-pie">Por destino: {paises.map((p) => `${p.pais ? nombrePais(p.pais) : 'sin destino'} ${kilos(p[`${k}_kg`])}`).join(' · ')}</p> : null}
      {Object.values(b.gastos[k]).some(Number) ? <p className="gd-pie">Fletes y gastos aparte: {montos(b.gastos[k])}</p> : null}</>;
  };
  const bloque = (titulo: string, b: Bloque) => (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2></div>
      <h3 className="gd-subtitulo">Confirmadas ante el SIN <span>{facturas(b.confirmadas)}</span></h3>
      {tabla(b, 'confirmado') ?? <p className="erp-vacio">Ninguna en este período.</p>}{pie(b, 'confirmado')}
      {b.pendientes_sin ? <div className="gd-provisional"><h3 className="gd-subtitulo">Pendientes de comprobar ante el SIN: cifras provisionales <span>{facturas(b.pendientes_sin)}</span></h3>{tabla(b, 'pendiente')}{pie(b, 'pendiente')}</div> : null}
    </section>);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Ventas facturadas" ayuda="Según las facturas del SIN de los expedientes, por fecha de emisión. No cambia Finanzas ni inventario." />
      <p><Link href="/expedientes/ventas/sin">Comparar con el reporte de ventas del SIN</Link> · <Link href="/expedientes/ventas/parametros">Unidades y límites</Link> · <Link href="/expedientes/caipj">Clasificación para el CAIPJ</Link></p>
      <form className="erp-tarjeta gd-periodo" key={`${desde}${hasta}${planta}`}>
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} /><CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} />
        {yo.plantas.length > 1 ? <label className="erp-campo">Planta<select name="planta" defaultValue={planta}><option value="">Todas</option>{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label> : null}
        <button className="boton">Ver</button>
      </form>
      {error || !v ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudieron leer las ventas.')}</p> : <>
        {v.provisional ? <p className="erp-aviso espera">Período provisional: hay facturas sin comprobar ante el SIN o que todavía no se cuentan. Solo las cifras confirmadas sirven para el informe CAIPJ.</p> : null}
        <div className="gd-dos">{bloque('Ventas nacionales', v.nacional)}{bloque('Exportaciones', v.exportacion)}</div>
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Kilos por producto y mercado</h2></div>
          {v.utilizacion.length === 0 ? <p className="erp-vacio">Todavía no hay kilos que mostrar.</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
              <thead><tr><th>Producto</th><th className="num">Nacional, confirmados</th><th className="num">Nacional, pendientes</th><th className="num">Exportación, confirmados</th><th className="num">Exportación, pendientes</th></tr></thead>
              <tbody>{v.utilizacion.map((p) => <tr key={p.producto_id}><td><strong>{p.producto}</strong></td><td className="num" data-t="Nacional, confirmados"><strong>{kg(p.nacional.confirmado_kg)}</strong></td><td className="num gd-alerta" data-t="Nacional, pendientes">{kg(p.nacional.pendiente_kg)}</td><td className="num" data-t="Exportación, confirmados"><strong>{kg(p.exportacion.confirmado_kg)}</strong></td><td className="num gd-alerta" data-t="Exportación, pendientes">{kg(p.exportacion.pendiente_kg)}</td></tr>)}</tbody></table></div>)}
          <p className="gd-pie">Es la base para la utilización del informe CAIPJ. No se calcula ningún porcentaje: su fórmula se definirá con los formularios oficiales y los informes históricos.</p>
        </section>
        {k?.clases.length ? <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Productos y servicios</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
            <thead><tr><th>Clase</th><th>Mercado</th><th className="num">Importe</th><th className="num">Kilos vendidos</th><th className="num">Kilos procesados como servicio</th></tr></thead>
            <tbody>{k.clases.map((x) => <tr key={`${x.mercado}${x.clase}${x.moneda}`}><td><strong>{CLASE[x.clase]}</strong></td><td data-t="Mercado">{x.mercado === 'nacional' ? 'Nacional' : 'Exportación'}</td><td className="num" data-t="Importe">{importe(x.importe, x.moneda)}</td><td className="num" data-t="Kilos vendidos">{x.kg_vendidos === null ? '—' : kg(x.kg_vendidos)}</td><td className="num" data-t="Kilos procesados">{x.kg_procesados === null ? '—' : kg(x.kg_procesados)}</td></tr>)}</tbody></table></div>
          {k.corregidos || k.sin_respaldo || k.sin_clase ? <p className="gd-pie">{[k.corregidos && `Con corrección operativa autorizada: ${k.corregidos}`, k.sin_respaldo && `Con una conversión escrita a mano, sin equivalencia autorizada: ${k.sin_respaldo}`, k.sin_clase && `Con la clase por confirmar: ${k.sin_clase}`].filter(Boolean).join(' · ')} (renglones)</p> : null}
        </section> : null}
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Facturas que todavía no se cuentan</h2><span>{v.pendientes.length || ''}</span></div>
          {v.pendientes.length === 0 ? <p className="erp-vacio">Todas las facturas del período se cuentan.</p> : (
            <ul className="gd-lista">{v.pendientes.map((p) => (
              <li key={p.factura_id}><span className="gd-texto"><Link href={`/expedientes/${p.expediente_id}?ver=facturas`}><strong>Factura {p.numero ?? 'sin número'}</strong></Link> · {p.codigo} · {p.fecha ? fechaBo(p.fecha) : 'sin fecha'}<br /><small>{p.motivos.join(' · ')}</small></span><span>{importe(p.total, p.moneda)}</span></li>))}</ul>)}
        </section></>}
    </>
  );
}
