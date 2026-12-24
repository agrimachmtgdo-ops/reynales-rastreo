import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { hoyLaPaz } from '@/lib/erp';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import type { VentaFormulario } from '@/lib/gd/caipj/formulario';
import { esCodigo, ESTADO_PRECIO, type EstadoPrecio } from '@/lib/gd/caipj/referencias';
import { importe } from '@/lib/gd/textos';
import { crearClienteServidor } from '@/lib/supabase/server';
import { Chip } from '../../(panel)/erp/Controles';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import { quienSoy } from '../datos';
import Borrador from './Borrador';

export const dynamic = 'force-dynamic';
type Montos = Record<string, number>;
interface Lado { tm: number; tm_confirmadas: number; facturas: number; pendientes: number }
interface Venta { factura_id: string; expediente_id: string; codigo_expediente: string; renglon: number; lista: 'nacional' | 'exportacion' | 'por_validar' | 'excluida'; codigo: string | null; por: string; fecha: string; numero: string | null; cuf: string | null; comprador_nit: string | null; comprador: string | null; descripcion: string; cantidad: number | null; unidad: string | null; tm: number | null; moneda: string; precio_fiscal_tm: number | null; importe_fiscal: number | null; precio_referencia: number | null; moneda_referencia: string | null; respaldo_referencia: string | null; importe_referencia: number | null; estado_referencia: EstadoPrecio | null; precio_que_va: 'fiscal' | 'referencia' | null; corregido: boolean; confirmada: boolean; falta: string[] }
interface Clasificacion { desde: string; hasta: string; completa: boolean; bloqueos: string[]; productos: { codigo: string; nombre: string; anexo: string; nacional: Lado & { fiscal: Montos; referencia: Montos | null }; exportacion: Lado }[]; ventas: Venta[]; sin_detalle: { factura_id: string; expediente_id: string; codigo: string; numero: string | null; fecha: string | null; motivos: string[] }[] }
const MESES = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'];
const tm = (n: number | null) => (n === null ? 'Sin convertir' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 3 })} TM`); const montos = (x: Montos | null) => Object.entries(x ?? {}).map(([m, v]) => importe(v, m)).join(' + ') || '—';

/** CAIPJ-02. Lo facturado, separado para el informe quincenal. Arma borradores sobre la plantilla de la empresa: no aprueba ni presenta nada. */
export default async function PaginaCaipj({ searchParams }: { searchParams: Promise<{ gestion?: string; mes?: string; quincena?: string; planta?: string }> }) {
  const [q, yo] = await Promise.all([searchParams, quienSoy()]); if (!yo.ve_todo) redirect('/expedientes');
  const hoy = hoyLaPaz(); const actual = Number(hoy.slice(0, 4)); const entre = (x: string | undefined, a: number, b: number, si: number) => { const n = Number(x); return Number.isInteger(n) && n >= a && n <= b ? n : si; };
  const gestion = entre(q.gestion, 2020, actual + 1, actual); const mes = entre(q.mes, 1, 12, Number(hoy.slice(5, 7))); const quincena = q.quincena === 'mes' ? null : entre(q.quincena, 1, 2, Number(hoy.slice(8)) <= 15 ? 1 : 2); const planta = yo.plantas.some((p) => p.id === q.planta) ? q.planta! : '';
  const s = await crearClienteServidor(); const { data, error } = await s.rpc('caipj_clasificacion', { p_gestion: gestion, p_mes: mes, p_quincena: quincena, p_unidad: planta || null }); const c = data as Clasificacion | null; const de = (l: Venta['lista']) => (c?.ventas ?? []).filter((v) => v.lista === l);
  const factura = (v: Venta) => <><Link href={`/expedientes/${v.expediente_id}`}>Factura {v.numero ?? 'sin número'}</Link><span className="erp-secundario">{fechaBo(v.fecha)} · {v.codigo_expediente}</span></>; const estado = (v: Venta) => (v.falta.length ? <Chip tono="espera">Pendiente</Chip> : <Chip tono="ok">Completa</Chip>); const producto = (v: Venta) => <>{v.descripcion}{v.falta.length ? <span className="erp-secundario">Pendiente: {v.falta.join('. ')}.</span> : null}</>;
  const cantidad = (v: Venta) => <>{tm(v.tm)}<span className="erp-secundario">{v.cantidad ?? '?'} {v.unidad ?? 'sin unidad'}{v.corregido ? ', con corrección autorizada' : ''}</span></>;
  const paraFormulario = de('nacional').flatMap((v): VentaFormulario[] => (v.codigo && esCodigo(v.codigo) ? [{ codigo: v.codigo, nit: v.comprador_nit ?? '', nombre: v.comprador ?? '', numero: v.numero ?? '', fecha: v.fecha, tm: v.tm, fiscal_tm: v.tm && v.importe_fiscal !== null ? v.importe_fiscal / v.tm : null, moneda: v.moneda, referencia_tm: v.precio_referencia, moneda_referencia: v.moneda_referencia ?? '', estado_referencia: v.estado_referencia ?? '' }] : []));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Clasificación para el CAIPJ" ayuda="Separa lo facturado de los tres productos. Va por fecha de emisión y no cambia ninguna factura." />
      <p><Link href="/expedientes/caipj/catalogo">Productos y precios de referencia</Link> · <Link href="/expedientes/caipj/existencias">Existencias</Link> · <Link href="/expedientes/ventas">Ventas facturadas</Link></p>
      <form className="erp-tarjeta gd-periodo" key={`${gestion}${mes}${quincena}${planta}`}>
        <label className="erp-campo">Gestión<select name="gestion" defaultValue={gestion}>{Array.from({ length: 4 }, (_, i) => actual + 1 - i).map((x) => <option key={x}>{x}</option>)}</select></label>
        <label className="erp-campo">Mes<select name="mes" defaultValue={mes}>{MESES.map((x, i) => <option key={x} value={i + 1}>{x}</option>)}</select></label>
        <label className="erp-campo">Período<select name="quincena" defaultValue={quincena ?? 'mes'}><option value="1">Primera quincena</option><option value="2">Segunda quincena</option><option value="mes">Mes completo</option></select></label>
        {yo.plantas.length > 1 ? <label className="erp-campo">Planta<select name="planta" defaultValue={planta}><option value="">Todas</option>{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label> : null}
        <button className="boton">Ver</button>
      </form>
      {error || !c ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudo leer la clasificación.')}</p> : <>
        <p className={`erp-aviso ${c.completa ? 'ok' : 'espera'}`}>Del {fechaBo(c.desde)} al {fechaBo(c.hasta)}. {c.completa ? 'No falta ningún dato de lo facturado.' : 'Faltan datos: con esto se pueden sacar borradores, no aprobar un formulario.'}</p>
        {c.bloqueos.length ? <div className="erp-aviso error"><strong>Impide aprobar</strong><ul>{c.bloqueos.map((b) => <li key={b}>{b}</li>)}</ul></div> : null}
        <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Los tres productos</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Producto</th><th className="num">Ventas nacionales</th><th className="num">Importe facturado</th><th className="num">Importe con precio de referencia</th><th className="num">Exportaciones</th></tr></thead>
            <tbody>{c.productos.map((p) => <tr key={p.codigo}><td><strong>{p.nombre}</strong><span className="erp-secundario">Anexo {p.anexo}</span></td><td className="num" data-t="Ventas nacionales">{p.nacional.facturas ? <strong>{tm(p.nacional.tm)}</strong> : 'Sin movimiento'}</td><td className="num" data-t="Importe facturado">{montos(p.nacional.fiscal)}</td><td className="num" data-t="Importe con precio de referencia">{p.nacional.facturas && !p.nacional.referencia ? 'Falta el precio' : montos(p.nacional.referencia)}</td><td className="num" data-t="Exportaciones">{p.exportacion.facturas ? tm(p.exportacion.tm) : '—'}</td></tr>)}</tbody></table></div>
          <p className="gd-pie">Las exportaciones van para el control de uso y el balance. No entran en el formulario de ventas nacionales.</p></section>
        <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Ventas nacionales</h2></div>
          {de('nacional').length === 0 ? <p className="erp-vacio">Sin movimiento en este período.</p> : <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Factura</th><th>Comprador</th><th>Producto</th><th className="num">Cantidad</th><th className="num">Según la factura</th><th className="num">Con precio de referencia</th><th /></tr></thead>
            <tbody>{de('nacional').map((v) => <tr key={`${v.factura_id}${v.renglon}`}><td>{factura(v)}</td><td data-t="Comprador">{v.comprador ?? '—'}<span className="erp-secundario">{v.comprador_nit}</span></td><td data-t="Producto">{producto(v)}</td><td className="num" data-t="Cantidad">{cantidad(v)}</td><td className="num" data-t="Según la factura">{v.importe_fiscal === null ? '—' : importe(v.importe_fiscal, v.moneda)}<span className="erp-secundario">{v.precio_fiscal_tm === null ? '' : `${importe(v.precio_fiscal_tm, v.moneda)} por TM`}</span></td>
              <td className="num" data-t="Con precio de referencia">{v.importe_referencia === null ? '—' : importe(v.importe_referencia, v.moneda_referencia!)}<span className="erp-secundario">{v.precio_referencia === null ? '' : `${importe(v.precio_referencia, v.moneda_referencia!)} por TM. ${ESTADO_PRECIO[v.estado_referencia ?? 'verbal']}: ${v.respaldo_referencia}`}</span></td><td>{estado(v)}</td></tr>)}</tbody></table></div>}</section>
        {quincena ? <Borrador gestion={gestion} mes={mes} quincena={quincena as 1 | 2} ventas={paraFormulario} sinValidar={de('por_validar').length + c.sin_detalle.length} /> : null}
        {de('exportacion').length ? <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Exportaciones, para uso y balance</h2></div>
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Factura</th><th>Comprador</th><th>Producto</th><th className="num">Cantidad</th><th className="num">Según la factura</th><th /></tr></thead><tbody>{de('exportacion').map((v) => <tr key={`${v.factura_id}${v.renglon}`}><td>{factura(v)}</td><td data-t="Comprador">{v.comprador ?? '—'}</td><td data-t="Producto">{producto(v)}</td><td className="num" data-t="Cantidad">{cantidad(v)}</td><td className="num" data-t="Según la factura">{v.importe_fiscal === null ? '—' : importe(v.importe_fiscal, v.moneda)}</td><td>{estado(v)}</td></tr>)}</tbody></table></div></section> : null}
        {de('por_validar').length || c.sin_detalle.length ? <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>Por validar</h2><span>Lo decide una persona en el catálogo o en el expediente</span></div><ul className="gd-lista">
          {de('por_validar').map((v) => <li key={`${v.factura_id}${v.renglon}`}><span className="gd-texto"><strong>{v.descripcion}</strong><br /><small>{v.por}</small></span><span>{factura(v)}</span></li>)}
          {c.sin_detalle.map((x) => <li key={x.factura_id}><span className="gd-texto"><Link href={`/expedientes/${x.expediente_id}`}>Factura {x.numero ?? 'sin número'}, {x.codigo}</Link><br /><small>{x.motivos.join('. ')}</small></span></li>)}</ul></section> : null}
        {de('excluida').length ? <details className="erp-tarjeta erp-tarjeta-tabla"><summary>Fuera del informe: {de('excluida').length === 1 ? '1 renglón' : `${de('excluida').length} renglones`}</summary><ul className="gd-lista">{de('excluida').map((v) => <li key={`${v.factura_id}${v.renglon}`}><span className="gd-texto"><strong>{v.descripcion}</strong><br /><small>{v.por}</small></span><span>{factura(v)}</span></li>)}</ul></details> : null}
      </>}
    </>);
}
