import { Fragment } from 'react';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import BotonImprimir from '@/componentes/BotonImprimir';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { hoyBolivia } from '@/lib/reportes';
import { leerCorte } from '@/lib/inventarioCorte';
import { PRESENTACIONES } from '@/lib/lotes';
import { nombreEstadoLote } from '@/lib/lotesProducidos';
import { METODO_ALMACEN } from '@/lib/kardexLotes';
import { METODO_CONTEO } from '@/lib/confiabilidad';
import {
  CATEGORIAS, SIN_LIBRO, consultaExistencias, detalleEnvases, envases, kg, leerFiltrosExistencias, lugaresFiltro, resumirExistencias, type FilaProducto, type LoteFila, type RespuestaExistencias,
} from '@/lib/almacenes';
import { falloAlmacen, leerSectores } from '@/lib/almacenesServidor';
import '../almacenes.css';

export const dynamic = 'force-dynamic';
const RUTA = '/almacen/existencias';
const nombreMetodo = (m: string) => (m === 'silo' ? 'Conteo de silo' : (METODO_CONTEO as Record<string, string>)[m] ?? METODO_ALMACEN[m] ?? m);
const hace90 = (hoy: string) => { const d = new Date(`${hoy}T12:00:00Z`); d.setUTCDate(d.getUTCDate() - 90); return d.toISOString().slice(0, 10); };

/** Almacenes › Existencias: qué hay de cada producto, cuánto a granel y cuánto envasado, y dónde está. */
export default async function PaginaExistenciasAlmacen({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const aviso = (await avisoSinAcceso(RUTA)) ?? (await avisoConteoAbierto('Existencias'));
  if (aviso) return aviso;
  const p = await searchParams, f = leerFiltrosExistencias(p), corte = leerCorte(f.corte);
  const supabase = await crearClienteServidor();
  const [{ data, error }, { sectores }] = await Promise.all([supabase.rpc('alm_existencias', { p_corte: corte?.toISOString() ?? null }), leerSectores(supabase)]);
  const ex = data as RespuestaExistencias | null, hoy = hoyBolivia();
  const r = ex ? resumirExistencias(ex.lotes, f) : null;
  const lugares = ex ? lugaresFiltro(ex.lotes, sectores.filter((s) => s.activo)) : [];
  const hayFiltro = !!(f.q || f.categoria || f.ubicacion || f.presentacion), sinLibro = f.categoria && SIN_LIBRO.includes(f.categoria);
  const alcance = [f.categoria && CATEGORIAS.find((c) => c.id === f.categoria)!.nombre, f.ubicacion && (lugares.flatMap((g) => g.opciones).find((o) => o.id === f.ubicacion)?.nombre ?? 'Lugar elegido'),
    f.presentacion && PRESENTACIONES.find((x) => x.id === f.presentacion)?.nombre, f.q && `«${f.q}»`].filter(Boolean).join(' · ') || 'Toda la planta';

  return (<><AvisoLectura />
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera alm-cabecera">
        <div><h1>Existencias</h1><p>{ex ? `${ex.actual ? 'Según los libros, a' : 'Según los libros, a la hora consultada:'} ${fechaHoraBo(ex.corte)}` : 'Producto en silos y naves.'}</p></div>
        <div className="acciones-lotes no-imprimir"><Link className="boton secundario" href="/existencias">Reservas y estados</Link><Link className="boton secundario" href="/lotes">Lista de lotes</Link><BotonImprimir texto="Imprimir" /></div>
      </div>
      <form className="kx-filtros no-imprimir" method="get" action={RUTA}>
        <label>Producto o lote<input name="q" defaultValue={f.q} maxLength={40} placeholder="Ej. harina" autoComplete="off" /></label>
        <label>Categoría<select name="categoria" defaultValue={f.categoria}><option value="">Todas</option>{CATEGORIAS.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}</select></label>
        <label>Ubicación<select name="ubicacion" defaultValue={f.ubicacion}><option value="">Todas</option>
          {lugares.map((g) => <optgroup key={g.grupo} label={g.grupo}>{g.opciones.map((o) => <option key={o.id} value={o.id}>{o.nombre}</option>)}</optgroup>)}</select></label>
        <button className="boton" type="submit">Filtrar</button>
        <details className="alm-mas" open={!!(f.presentacion || f.corte)}><summary>Más filtros</summary><div>
          <label>Presentación<select name="presentacion" defaultValue={f.presentacion}><option value="">Todas</option>{PRESENTACIONES.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select></label>
          <label>A la fecha y hora<input type="datetime-local" name="corte" defaultValue={f.corte} max={`${hoy}T23:59`} /></label>
        </div></details>
        {(hayFiltro || f.corte) && <div className="kx-atajos"><Link className="kx-atajo" href={RUTA}>Quitar filtros</Link></div>}
      </form>

      {error && <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer las existencias', error)}</div>}
      {sinLibro && <p role="status">El ERP todavía no lleva existencias de {CATEGORIAS.find((c) => c.id === f.categoria)!.nombre.toLowerCase()}. No significa que no haya.</p>}
      {r && ex && !sinLibro && (<>
        {!ex.actual && <p className="kx-gris" role="status">Consulta al pasado: muestra libros y sectores de esa hora. Reservas, entregas y camiones en patio solo se conocen en el momento actual.</p>}
        <div className="kx-cifras" aria-label="Subtotal según los filtros">
          <div className="kx-cifra"><span>Total</span><strong>{kg(r.totalKg)}</strong><small>{alcance}</small></div>
          <div className="kx-cifra"><span>Granel</span><strong>{kg(r.granelKg)}</strong><small>Sin envasar</small></div>
          <div className="kx-cifra"><span>Envasado</span><strong>{kg(r.envasadoKg)}</strong><small>Sacos y big bags</small></div>
          <div className="kx-cifra"><span>Ubicación por confirmar</span><strong>{kg(r.sinUbicarKg)}</strong><small>{r.verificar ? `${r.verificar} ${r.verificar === 1 ? 'lote' : 'lotes'} por verificar` : 'Incluido en el total'}</small></div>
        </div>
        {(r.entregaKg > 0 || r.directaKg > 0 || (r.patioKg ?? 0) > 0) && (
          <ul className="alm-aparte" aria-label="Producto en tránsito dentro de la planta">
            {r.entregaKg > 0 && <li><strong>En entrega: {kg(r.entregaKg)}</strong><small>Envasado que nadie recibió todavía. Está en el total.</small></li>}
            {r.directaKg > 0 && <li><strong>Para carga directa: {kg(r.directaKg)}</strong><small>No pasa por nave. Está en el total.</small></li>}
            {(r.patioKg ?? 0) > 0 && <li><strong>Cargado sin salida: {kg(r.patioKg!)}</strong><small>En camión, dentro de la planta. No está en el total.</small></li>}
          </ul>)}
        {r.filas.length === 0 ? <p className="vacio-kx">No hay existencias con estos filtros.</p> : (
          <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada tabla-existencias">
            <thead><tr><th>Producto</th><th className="num">Granel</th><th className="num">Envasado</th><th className="num">Total</th></tr></thead>
            <tbody>{r.filas.map((x, i) => (<Fragment key={x.id}>
              {(i === 0 || r.filas[i - 1]!.categoria !== x.categoria) && <tr className="alm-categoria"><th colSpan={4} scope="colgroup">{CATEGORIAS.find((c) => c.id === x.categoria)!.nombre}</th></tr>}
              <Fila x={x} abierta={p.ver === x.id} href={`${RUTA}?${consultaExistencias(f, p.ver === x.id ? {} : { ver: x.id })}#p-${x.id}`} desde={hace90(hoy)} />
            </Fragment>))}</tbody>
            <tfoot><tr><td>Total de lo mostrado</td><td data-etiqueta="Granel" className="num kx-nowrap">{kg(r.granelKg)}</td><td data-etiqueta="Envasado" className="num kx-nowrap">{kg(r.envasadoKg)}</td><td data-etiqueta="Total" className="num kx-nowrap">{kg(r.totalKg)}</td></tr></tfoot>
          </table></div>)}
        <p className="kx-gris kx-pie">Materiales de empaque e insumos auxiliares no tienen existencias en el ERP.</p>
      </>)}
    </section></>);
}

function Fila({ x, abierta, href, desde }: { x: FilaProducto; abierta: boolean; href: string; desde: string }) {
  return (<>
    <tr id={`p-${x.id}`}>
      <td data-etiqueta="Producto"><Link className="alm-abrir" href={href} scroll={false} aria-expanded={abierta} aria-label={`${abierta ? 'Cerrar' : 'Ver'} lotes de ${x.nombre}`}>{x.nombre}</Link>
        <div className="detalle">{x.lotes.length} {x.lotes.length === 1 ? 'lote' : 'lotes'}{x.sinUbicarKg > 0 ? ` · ${kg(x.sinUbicarKg)} por ubicar` : ''}{x.verificar ? <span className="kx-marca">Por verificar</span> : null}</div></td>
      <td data-etiqueta="Granel" className="num kx-nowrap">{x.lotes.some((y) => y.unidades == null) ? kg(x.granelKg) : '—'}</td>
      <td data-etiqueta="Envasado" className="num">{x.envases.length ? <>{kg(x.envasadoKg)}{x.envases.map((e) => <div key={e.presentacion} className="detalle">{envases(e.presentacion, e.unidades)}</div>)}</> : '—'}</td>
      <td data-etiqueta="Total" className="num kx-nowrap"><strong>{kg(x.totalKg)}</strong></td>
    </tr>
    {abierta && <tr className="alm-detalle"><td colSpan={4}><ul className="alm-lotes">{x.lotes.map((y) => <Lote key={y.l.lote_id} y={y} desde={desde} />)}</ul></td></tr>}
  </>);
}

function Lote({ y: { l, partes, kg: k, verificar }, desde }: { y: LoteFila; desde: string }) {
  return (<li>
    <div className="alm-lote-cabeza"><strong>{l.codigo}</strong><strong>{kg(k)}</strong></div>
    <div className="alm-datos"><span>{l.producto}</span><span>{l.impedimento ?? nombreEstadoLote(l.estado)}</span>{l.vence && <span>Vence {fechaBo(l.vence)}</span>}
      {l.reservado_kg != null && <><span>Reservado {kg(l.reservado_kg)}</span><span>Disponible {kg(l.disponible_kg ?? 0)}</span></>}
      <span>{l.comprobado ? `Comprobado ${fechaHoraBo(l.comprobado.en)}, ${nombreMetodo(l.comprobado.metodo).toLowerCase()}` : 'Sin conteo físico registrado'}</span></div>
    <ul className="alm-partes">{partes.map((q) => <li key={q.clave}><span>{q.lugar}</span><span className="kx-gris">{detalleEnvases(l, q)}</span><span className="num kx-nowrap">{kg(q.kg)}</span></li>)}</ul>
    {verificar.map((v) => <p key={v} className="texto-ambar" style={{ margin: '8px 0 0' }}>Por verificar: {v.charAt(0).toLowerCase() + v.slice(1)}.</p>)}
    <div className="alm-enlaces no-imprimir"><Link href={`/lotes/movimientos?clase=todos&lote=${encodeURIComponent(l.codigo)}&desde=${desde}`}>Ver Kardex</Link><Link href={`/lotes/${l.lote_id}`}>Ficha del lote</Link></div>
  </li>);
}
