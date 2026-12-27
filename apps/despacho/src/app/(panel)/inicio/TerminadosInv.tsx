'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { Fragment, useEffect, useState, type ReactNode } from 'react';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { textoLimite, type ClasePT, type FaltaPT, type FilaPT, type PresentacionPT, type TerminadosVista } from '@/lib/panel/terminadosInv';
import { Ficha, unidadesDe } from './ComposicionInv';
import { AbrirLote, Caja, Linea, Lote, Marca, Retirado, Tabla, es, formato, n, useVigencia } from './PiezasInv';

/** Terminados, producto por producto, sobre el mismo corte del Resumen. Solo consulta: aquí no se libera, reserva, envasa ni ajusta nada. */
const kg = formato(false), TODOS = '';
const ESTADOS = [{ id: '', texto: 'Todos' }, { id: 'liberado', texto: 'Liberado' }, { id: 'sin-liberar', texto: 'Sin liberar' }, { id: 'reservado', texto: 'Con reserva formal' }, { id: 'sin-reserva', texto: 'Liberado sin reserva formal' }] as const;
export interface Filtro { estado: string; clase: string; presentacion: string; lugar: string }
const LIMPIO: Filtro = { estado: '', clase: '', presentacion: '', lugar: '' };

function Libre({ f }: { f: Pick<FilaPT, 'libre' | 'validar'> }) {
  return f.validar ? <><Marca tono="atencion">Por validar</Marca><small className="ri-bajo">Entre {kg(f.libre.min)} y {kg(f.libre.max)}</small></> : <>{kg(f.libre.min)}</>;
}
function Falta({ f }: { f: FaltaPT | null }) {
  if (!f) return <>Sin dato</>;
  return <>{f.total > 0 ? <strong>{kg(f.total)}</strong> : 'Nada'}{f.calidad > 0 && <small className="ri-bajo">Espera dictamen: {kg(f.calidad)}</small>}{f.comercial > 0 && <small className="ri-bajo">Espera que Comercial defina el pedido: {kg(f.comercial)}</small>}{f.firme > 0 && <small className="ri-bajo">Hay que producir: {kg(f.firme)}</small>}{f.posible > 0 && <small className="ri-bajo">Subiría {kg(f.posible)} si lo asignado no le sirve al pedido sin especificar</small>}{f.envasar > 0 && <small className="ri-bajo">Aparte, por envasar: {kg(f.envasar)}</small>}</>;
}
const Decision = ({ f }: { f: FilaPT }) => (f.pasos[0] ? <><strong>{f.pasos[0].quien}</strong><small className="ri-bajo">{f.pasos[0].que}{f.pasos[0].fecha ? `. Entrega del ${fechaBo(f.pasos[0].fecha)}` : ''}</small></> : <>Ninguna</>);
const Limitacion = ({ f }: { f: FilaPT }) => (f.limites[0] ? <>{textoLimite(f.limites[0], kg)}<small className="ri-bajo">Responsable: {f.limites[0].quien}</small></> : <>{f.kg > 0 ? 'Nada lo limita' : 'Sin saldo en libros'}</>);

function Presentaciones({ xs, titulo, ver }: { xs: PresentacionPT[]; titulo: string; ver: (p: string) => void }) {
  return <Tabla titulo={titulo} vacio="Sin saldo en libros." cols={[{ t: 'Presentación' }, { t: 'Unidades', der: true }, { t: 'En libros', der: true }, { t: 'Sin liberar', der: true }, { t: 'Con reserva formal', der: true }, { t: 'Detalle' }]}
    filas={xs.map((y) => [y.presentacion, <>{y.nominal === null ? 'Sin envasar' : y.unidades === null ? <Marca tono="atencion">Faltan las unidades</Marca> : unidadesDe(y)}{!!y.diferencia && <small className="ri-bajo">{kg(y.diferencia)} frente al nominal</small>}</>, kg(y.kg), y.sinLiberar > 0 ? <Marca tono="alerta">{kg(y.sinLiberar)}</Marca> : kg(0), kg(y.reserva), <button key="v" type="button" className="ri-ver" onClick={() => ver(y.presentacion)}>Ver {n(y.lotes, 'lote', 'lotes')}</button>])} />;
}
/** Harina abre sus presentaciones; un producto con clases abre primero cada clase. Un pedido sin clase queda aparte: no se reparte. */
function Desglose({ f, ver }: { f: FilaPT; ver: (x: Partial<Filtro>) => void }) {
  if (!f.clases.some((c) => c.kg > 0)) return <p className="pg-vacio">Sin saldo en libros.</p>;
  if (!f.conClases) return <Presentaciones titulo={`${f.nombre}, por presentación`} xs={f.clases.flatMap((c) => c.presentaciones)} ver={(presentacion) => ver({ presentacion })} />;
  const pide = (c: ClasePT) => [c.faltante > 0 && `faltan ${kg(c.faltante)} para pedidos`, c.envasar > 0 && `${kg(c.envasar)} por envasar`].filter(Boolean).join('; ');
  return (
    <div>{f.clases.filter((c) => c.kg > 0 || c.faltante > 0 || c.envasar > 0).map((c) => (
      <details key={c.clase} className="ri-producto pt-clase">
        <summary><span><strong>{c.falta && !c.kg ? 'Pedidos sin clase' : c.clase}</strong><small>{c.kg > 0 && <>Libre: {c.validar ? `por validar, entre ${kg(c.libre.min)} y ${kg(c.libre.max)}` : kg(c.libre.min)}{c.sinLiberar > 0 ? `; ${kg(c.sinLiberar)} sin liberar` : ''}</>}{pide(c) && `${c.kg > 0 ? '; ' : ''}${pide(c)}`}</small></span><b>{kg(c.kg)}</b></summary>
        <Presentaciones titulo={`${f.nombre}, ${c.clase}, por presentación`} xs={c.presentaciones} ver={(presentacion) => ver({ clase: c.clase, presentacion })} />
      </details>
    ))}{f.validar && <p className="pg-nota">El mismo pedido sin especificar puede tomar de cualquiera: los mínimos de cada clase no se suman. Una clase no cubre a otra.</p>}</div>
  );
}

function Lotes({ v, id, x, poner }: { v: TerminadosVista; id: string; x: Filtro; poner: (x: Filtro) => void }) {
  const suyas = v.fichas.filter((f) => !id || f.base === id), de = (k: 'clase' | 'presentacion' | 'donde') => [...new Set(suyas.map((f) => f[k]))].sort((a, b) => a.localeCompare(b, 'es', { numeric: true }));
  const xs = suyas.filter((f) => (!x.clase || f.clase === x.clase) && (!x.presentacion || f.presentacion === x.presentacion) && (!x.lugar || f.donde === x.lugar) && (x.estado === 'liberado' ? f.kg - f.restringido > 0 : x.estado === 'sin-liberar' ? f.restringido > 0 : x.estado === 'reservado' ? !!f.reservado : x.estado === 'sin-reserva' ? f.kg - f.restringido - (f.reservado ?? 0) > 0 : true)).sort((a, b) => (a.vence ?? '9').localeCompare(b.vence ?? '9') || a.fecha.localeCompare(b.fecha) || a.codigo.localeCompare(b.codigo));
  const elegir = (t: string, k: keyof Filtro, ops: string[]) => (ops.length > 1 || x[k] ? <label className="ri-elegir">{t}<select value={x[k]} onChange={(e) => poner({ ...x, [k]: e.target.value })}><option value="">Todas</option>{[...new Set([...ops, ...(x[k] ? [x[k]] : [])])].map((o) => <option key={o} value={o}>{o}</option>)}</select></label> : null), filtrado = Object.values(x).some(Boolean);
  return (
    <Caja id="pt-lotes" titulo="Lote por lote" nota="Toque un lote para ver Calidad, reservas, movimientos y dónde está. Sin reserva formal no quiere decir libre para vender: puede estar asignado a un pedido.">
      <div className="ri-filtros"><label className="ri-elegir">Estado<select value={x.estado} onChange={(e) => poner({ ...x, estado: e.target.value })}>{ESTADOS.map((o) => <option key={o.id} value={o.id}>{o.texto}</option>)}</select></label>{elegir('Clase', 'clase', de('clase'))}{elegir('Presentación', 'presentacion', de('presentacion'))}{elegir('Ubicación', 'lugar', de('donde'))}
        <p aria-live="polite">{filtrado ? 'En los lotes de este filtro' : 'En libros'}<strong>{kg(xs.reduce((s, f) => s + f.kg, 0))}</strong><small>{n(xs.length, 'lote', 'lotes')}</small></p>{filtrado && <button type="button" className="boton secundario" onClick={() => poner(LIMPIO)}>Quitar filtros</button>}</div>
      <Tabla titulo="Lote por lote" vacio="Ningún lote con ese filtro." cols={[{ t: 'Lote' }, { t: 'Clase y presentación' }, { t: 'Unidades', der: true }, { t: 'Ubicación' }, { t: 'En libros', der: true }, { t: 'Calidad' }, { t: 'Reserva formal', der: true }, { t: 'Vence' }]}
        filas={xs.map((f) => [<Lote key="l" id={f.id}>{f.codigo}</Lote>, <>{f.clase === 'Única' ? f.presentacion : `${f.clase}, ${f.presentacion.toLowerCase()}`}{!id && <small className="ri-bajo">{f.producto}</small>}</>, f.unidades === null ? '—' : `${es(f.unidades, 0)} ${f.unidad}`, f.donde, kg(f.kg), f.restringido > 0 ? <Marca tono="alerta">{f.estado}</Marca> : f.hayAnalisis === false ? <Marca tono="atencion">{f.estado}, sin análisis</Marca> : f.estado, kg(f.reservado), !f.vence ? 'Sin fecha' : f.vence < v.hoy ? <Marca tono="alerta">{fechaBo(f.vence)}, vencido</Marca> : fechaBo(f.vence)])} />
    </Caja>
  );
}
function Producto({ f }: { f: FilaPT }) {
  const c = f.cuenta, cubierto = (p: FilaPT['pedidos'][number]) => p.demanda - p.envasar - p.espera - p.producir;
  return (
    <>
      <div className="rg-dos">
        <Caja id="pt-cuenta" titulo="De los libros a lo libre">{c ? <dl><Linea t="En libros">{kg(f.kg)}</Linea><Linea t="Sin liberar">− {kg(f.sinLiberar)}</Linea><Linea t="A granel, liberado y por envasar">− {kg(c.granel)}</Linea><Linea t="Con reserva formal">− {kg(c.reserva)}</Linea><Linea t="Asignado a pedidos definidos">− {kg(c.asignado)}</Linea>{c.condicionado > 0 && <Linea t="Asignado a pedidos por validar" tono="atencion">{kg(c.condicionado)}</Linea>}<Linea t={<strong>Libre para ventas nuevas</strong>}><Libre f={f} /></Linea></dl> : <p className="pg-vacio">No se puede separar: faltan las existencias o los pedidos.</p>}</Caja>
        <Caja id="pt-pasos" titulo="Qué lo limita y qué decidir"><dl>{f.limites.map((x) => <Linea key={x.que} t={x.quien}>{textoLimite(x, kg)}</Linea>)}</dl>{f.pasos.length > 0 && <><p className="pg-nota">Decisiones, la entrega más próxima primero</p><ol className="pt-pasos">{f.pasos.map((p) => <li key={p.que}><strong>{p.quien}:</strong> {p.que}{p.fecha ? `. Entrega del ${fechaBo(p.fecha)}` : ''}</li>)}</ol></>}</Caja>
      </div>
      <Caja id="pt-pedidos" titulo="Pedidos de este producto" nota="La fecha es la carga planificada o, si no hay, la entrega acordada."><Tabla titulo="Pedidos de este producto" vacio={f.falta ? 'Sin pedidos abiertos.' : 'No se pudieron leer los pedidos: sin dato, no es ninguno.'} cols={[{ t: 'Pedido' }, { t: 'Entrega' }, { t: 'Pide' }, { t: 'Por entregar', der: true }, { t: 'Cubierto', der: true }, { t: 'Falta envasar', der: true }, { t: 'Espera dictamen', der: true }, { t: 'Falta producir', der: true }]}
        filas={f.pedidos.map((p) => [p.enlace ? <Link key="v" href={p.enlace}>{p.venta}</Link> : p.venta, p.vencida ? <Marca key="f" tono="alerta">{fechaBo(p.fecha)}, vencida</Marca> : fechaBo(p.fecha), p.porValidar.length ? <Marca key="e" tono="atencion">Falta {p.porValidar.join(' y ')}</Marca> : [p.clase !== 'Única' && p.clase, p.presentacion?.toLowerCase()].filter(Boolean).join(', '), kg(p.demanda), <>{kg(cubierto(p))}{p.reserva > 0 && <small className="ri-bajo">{kg(p.reserva)} con reserva formal</small>}</>, kg(p.envasar), kg(p.espera), kg(p.producir)])} /></Caja>
    </>
  );
}

export default function TerminadosInv({ v, inicial, planta, compromisos }: { v: TerminadosVista; inicial: { producto: string; filtro: Partial<Filtro> }; planta: string; compromisos: string }) {
  const [id, setId] = useState(inicial.producto), [abiertos, setAbiertos] = useState<string[]>([]), [x, setX] = useState<Filtro>({ ...LIMPIO, ...inicial.filtro }), [lote, setLote] = useState<string | null>(null), { refresh } = useRouter(), { vigencia, comprobar } = useVigencia(v.leido), retirado = vigencia === 'no';
  // Sin permiso, o con un conteo a ciegas, se vuelve a pedir la página: el servidor responde lo que hoy corresponde ver.
  useEffect(() => { if (retirado) { setLote(null); refresh(); } }, [retirado, refresh]);
  if (vigencia !== 'si') return <Retirado vigencia={vigencia} reintentar={() => { void comprobar(); refresh(); }} />;
  const f = v.filas.find((y) => y.id === id) ?? null, filas = f ? [f] : v.filas, elegibles = v.filas.filter((y) => y.id !== 'sin-producto');
  // La dirección guarda el producto elegido: al actualizar o compartir la página se abre el mismo.
  const elegir = (y: string, filtro: Partial<Filtro> = {}) => { setId(y); setX({ ...LIMPIO, ...filtro }); const u = new URL(window.location.href); for (const k of ['producto', 'presentacion', 'lugar', 'filtro']) u.searchParams.delete(k); if (y) u.searchParams.set('producto', y); window.history.replaceState(null, '', u); };
  const ver = (y: string, filtro: Partial<Filtro>) => { elegir(y, filtro); requestAnimationFrame(() => document.getElementById('ri-pt-lotes')?.scrollIntoView({ block: 'start' })); }, cambiar = (y: string) => setAbiertos((xs) => (xs.includes(y) ? xs.filter((z) => z !== y) : [...xs, y])), t = v.total, cols = ['Producto', 'En libros', 'Sin liberar', 'Libre para ventas nuevas', 'Qué lo limita', 'Falta contra pedidos', 'Siguiente decisión'], der = (k: number) => (k > 0 && k < 4 ? 'der' : undefined);
  const celdas = (c: ReactNode[]) => c.map((y, k) => <td key={k} data-t={cols[k]} className={der(k)}>{y}</td>);
  return (
    <AbrirLote value={setLote}><div className="ri">
      <p className="pt-corte"><strong>Libros al {fechaHoraBo(v.corte)}</strong>, hora de Bolivia, el mismo cálculo del Resumen. {v.sinLeer.length > 0 && <span className="pg-rojo">Fuentes sin leer: {v.sinLeer.join(', ')}.</span>}</p>
      <div className="pc-accesos pt-productos" role="group" aria-label="Producto">{[{ id: TODOS, nombre: 'Todos los productos' }, ...elegibles].map((y) => <button key={y.id} type="button" aria-pressed={id === y.id} onClick={() => elegir(y.id)}>{y.nombre}</button>)}</div>
      <Caja id="pt-resumen" titulo={f ? f.nombre : 'Producto por producto'} ver={<Link className="pg-detalle" href={compromisos}>Abrir Compromisos</Link>} nota="Libre es lo envasado y liberado que ningún pedido ni reserva tiene apartado, según los libros.">
        <div className="tabla-desplazable" tabIndex={0} role="region" aria-label="Terminados por producto"><table className="pg-tabla pg-apilable pt-tabla">
          <thead><tr>{cols.map((c, k) => <th key={c} scope="col" className={der(k)}>{c}</th>)}</tr></thead>
          <tbody>{filas.map((y) => { const abierto = !!f || abiertos.includes(y.id), hay = y.id !== 'sin-producto'; return (
            <Fragment key={y.id}>
              <tr>{celdas([!f && hay ? <button key="b" type="button" className="ri-ver pt-abrir" aria-expanded={abierto} aria-controls={`pt-${y.id}`} onClick={() => cambiar(y.id)}>{y.nombre}</button> : <strong key="s">{y.nombre}</strong>, kg(y.kg), y.sinLiberar > 0 ? <Marca tono="alerta">{kg(y.sinLiberar)}</Marca> : kg(0), <Libre key="l" f={y} />, <Limitacion key="m" f={y} />, <Falta key="f" f={y.falta} />, <Decision key="d" f={y} />])}</tr>
              {hay && abierto && <tr id={`pt-${y.id}`} className="pt-detalle"><td colSpan={cols.length}><Desglose f={y} ver={(z) => ver(y.id, z)} />{!f && <button type="button" className="boton secundario" onClick={() => elegir(y.id)}>Abrir pedidos y lotes</button>}</td></tr>}
            </Fragment>
          ); })}
            {!f && <tr className="pt-total">{celdas([<strong key="t">Total general</strong>, <strong key="k">{kg(t.kg)}</strong>, kg(t.sinLiberar), <Libre key="l" f={t} />, 'Lo que sobra de un producto no cubre a otro', <Falta key="f" f={t.falta} />, '—'])}</tr>}
          </tbody>
        </table></div>
        {!f && v.negativos > 0 && <p className="aviso-alerta">{n(v.negativos, 'lote tiene', 'lotes tienen')} saldo negativo por corregir y no entra en estos kilos.</p>}
      </Caja>
      {f && <Producto f={f} />}
      {(f || Object.values(x).some(Boolean)) && <Lotes v={v} id={id} x={x} poner={setX} />}
      <Ficha f={v.fichas.find((y) => y.id === lote) ?? null} kg={kg} planta={planta} cerrar={() => setLote(null)} sinCosto />
    </div></AbrirLote>
  );
}
