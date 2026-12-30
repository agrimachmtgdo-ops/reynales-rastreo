'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState, type ReactNode } from 'react';
import { useEmpresa } from '@/componentes/EmpresaContexto';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ESTADOS_PT, SIN_FILTRO_PT, camionDe, despachoDe, filtrosPT, libreDe, lotesPT, nombreVerPT, supuestoDe, tablasPT, textoTramoPT, tramoInicial, type CeldaPT, type FiltroPT, type TablaPT, type TramoPT } from '@/lib/panel/tablasPT';
import { TRAMOS_PT, VER_PT, conActividad, proyectar, textoLimite, textoPaso, type FilaPT, type TerminadosVista, type VerPT } from '@/lib/panel/terminadosInv';
import { Ficha } from './ComposicionInv';
import { AbrirLote, Caja, Linea, Lote, Retirado, Tabla, enUnidad as conUnidad, formato, n, useVigencia, type Kg } from './PiezasInv';

/** Terminados (01.03-C): primero el producto base y después seis vistas, sobre el mismo corte del Resumen. Solo consulta: aquí no se libera, reserva, envasa ni ajusta nada. */
interface Ir { (x: { id?: string; ver?: VerPT; filtro?: Partial<FiltroPT> }): void }
// La cifra no se separa de su unidad, ni la señal de su texto.
const enUnidad = (s: string, t: boolean) => conUnidad(s, t).replace(/(\d) (kg|t|días?|bultos?|sacos?)(?![\p{L}\d])/gu, '$1\u00a0$2');
const Marca = ({ tono, children }: { tono: 'bien' | 'atencion' | 'alerta'; children: ReactNode }) => <span className={`pg-tono ${tono}`}><span aria-hidden="true">{tono === 'bien' ? '✓' : tono === 'alerta' ? '▲' : '!'}</span>{'\u00a0'}{children}</span>;
interface Pinta { kg: Kg; t: boolean; ir: Ir }

function Celda({ c, kg, t, ir }: { c: CeldaPT } & Pinta) {
  const dato = c.t !== undefined ? (typeof c.n === 'number' ? c.t : enUnidad(c.t, t)) : kg(c.kg ?? null, c.falta), va = c.base !== undefined || c.ver || c.filtro;
  const texto: ReactNode = c.lote ? <Lote id={c.lote}>{dato}</Lote> : va ? <button type="button" className="ri-ver" onClick={() => ir({ ...(c.base !== undefined ? { id: c.base } : {}), ...(c.ver ? { ver: c.ver } : {}), ...(c.filtro ? { filtro: c.filtro } : {}) })}>{dato}</button> : c.enlace ? <Link className="ri-ver" href={c.enlace}>{dato}</Link> : c.fuerte ? <strong>{dato}</strong> : dato;
  return <>{c.tono ? <Marca tono={c.tono}>{texto}</Marca> : texto}{c.baja?.map((x) => <small key={x} className="ri-bajo">{enUnidad(x, t)}</small>)}</>;
}
const Cuadro = ({ x, ver, ...p }: { x: TablaPT; ver?: ReactNode } & Pinta) => <Caja id={`pt-${x.id}`} titulo={enUnidad(x.titulo, p.t)} nota={x.nota && enUnidad(x.nota, p.t)} ver={ver}><Tabla titulo={x.titulo} vacio={x.vacio} cols={x.cols} filas={x.filas.map((f) => f.map((c, i) => <Celda key={i} c={c} {...p} />))} /></Caja>;

/** Las cuatro respuestas de un producto: qué se puede vender, qué se puede cargar hoy, qué lo impide y qué sigue. */
function Respuestas({ f, ...p }: { f: FilaPT } & Pinta) {
  const l = f.limites[0], s = f.pasos[0];
  return <dl><div><dt>Libre confirmado</dt><dd><Celda c={libreDe(f)} {...p} /></dd></div><div><dt>Despacho verificable hoy</dt><dd><Celda c={despachoDe(f.hoy)} {...p} /></dd></div>{(!f.camion || f.camion.porSalir > 0 || f.camion.sinLiberar > 0 || f.camion.incierto > 0) && f.id !== 'sin-producto' && <div><dt>Cargado, pendiente de salida</dt><dd><Celda c={camionDe(f.camion)} {...p} /></dd></div>}<div><dt>Principal impedimento</dt><dd>{l ? <>{enUnidad(textoLimite(l), p.t)}<small className="ri-bajo">Responsable: {l.quien}</small></> : f.kg > 0 ? 'Ninguno' : 'Sin saldo en libros'}</dd></div><div><dt>Siguiente acción</dt><dd>{s ? <>{enUnidad(textoPaso(s), p.t)}<small className="ri-bajo">{s.quien}</small></> : 'Ninguna'}</dd></div></dl>;
}
/** El producto elegido queda a la vista mientras se recorren las seis vistas. */
const Producto = ({ f, ...p }: { f: FilaPT } & Pinta) => <section className="ma-ficha" aria-label={f.nombre}><div><small>{f.catalogo ? `En el catálogo: ${f.catalogo}` : 'Producto terminado'}</small><h2>{f.nombre}</h2><p><strong>{p.kg(f.kg)}</strong> en libros. Sin liberar: {p.kg(f.sinLiberar)}</p></div><Respuestas f={f} {...p} /></section>;
const Tarjetas = ({ fs, ...p }: { fs: FilaPT[] } & Pinta) => <div className="pt-tarjetas">{fs.map((f) => <section key={f.id} className="rg-decidir" aria-label={f.nombre}><header><h2>{f.nombre}</h2></header><p>{p.kg(f.kg)} en libros</p><Respuestas f={f} {...p} /><button type="button" className="boton secundario" aria-label={`Ver ${f.nombre}`} onClick={() => p.ir({ id: f.id })}>Ver el producto</button></section>)}</div>;

/** De los libros a lo libre, sin repetir kilos, y qué decide cada área. */
function Cuenta({ f, ...p }: { f: FilaPT } & Pinta) {
  const c = f.cuenta, { kg, t } = p;
  return (
    <div className="rg-dos">
      <Caja id="pt-cuenta" titulo="De los libros a lo libre">{c ? <dl><Linea t="En libros">{kg(f.kg)}</Linea><Linea t="Sin liberar">− {kg(f.sinLiberar)}</Linea><Linea t="A granel, liberado y por envasar">− {kg(c.granel)}</Linea><Linea t="Con reserva formal">− {kg(c.reserva)}</Linea><Linea t="Asignado a pedidos definidos">− {kg(c.asignado)}</Linea>{c.condicionado > 0 && <Linea t="Lo que podría tomar un pedido sin especificar" tono="atencion">− {kg(c.condicionado)}</Linea>}<Linea t={<strong>Libre para ventas nuevas</strong>}><Celda c={libreDe(f)} {...p} /></Linea>{c.carga > 0 && <Linea t="Aparte, cargado y sin salida">{kg(c.carga)}</Linea>}</dl> : <p className="pg-vacio">No se puede separar: faltan las existencias o los pedidos.</p>}</Caja>
      <Caja id="pt-pasos" titulo="Qué lo limita y qué decidir">{!f.limites.length && !f.pasos.length && <p className="pg-vacio">Nada por decidir.</p>}<dl>{f.limites.map((x) => <Linea key={x.que} t={x.quien}>{enUnidad(textoLimite(x), t)}</Linea>)}</dl>{f.pasos.length > 0 && <><p className="pg-nota">Decisiones, la entrega más próxima primero</p><ol className="pt-pasos">{f.pasos.map((x) => <li key={x.que}><strong>{x.quien}:</strong> {enUnidad(textoPaso(x), t)}</li>)}</ol></>}</Caja>
    </div>
  );
}

/** El plazo y dos supuestos. Nada de esto se guarda ni cambia un pedido o un dictamen. */
function Probar({ v, f, x, poner, kg, t }: { v: TerminadosVista; f: FilaPT | null; x: TramoPT; poner: (x: TramoPT) => void } & Pinta) {
  const s = supuestoDe(v, x), max = f && proyectar(f, { ...s, libera: null, acepta: Infinity }), r = f && proyectar(f, s), [crudo, setCrudo] = useState<Record<string, string>>({}), u = t ? 1000 : 1;
  const campo = (titulo: string, k: 'libera' | 'acepta', tope: number, vacio: string) => <label>{titulo}<input type="number" inputMode="decimal" min={0} max={tope / u} step="any" placeholder={vacio} value={crudo[k] ?? (k === 'libera' ? (x.libera === null ? '' : String(x.libera / u)) : x.acepta ? String(x.acepta / u) : '')} onChange={(e) => { setCrudo({ ...crudo, [k]: e.target.value }); const y = e.target.value.trim() === '' || !Number.isFinite(e.target.valueAsNumber) ? null : Math.max(0, e.target.valueAsNumber * u); poner({ ...x, [k]: k === 'acepta' ? y ?? 0 : y }); }} /></label>;
  return (
    <Caja id="pt-plazo" titulo={`Plazo: ${textoTramoPT(v, x)}`} nota={`Los supuestos viven en esta pantalla: no se guardan ni cambian un pedido o un dictamen.${f ? '' : ' Elija un producto para probar una liberación parcial.'}`}>
      <div className="pt-tramos" role="group" aria-label="Plazo">{[...TRAMOS_PT, { id: 'rango' as const, texto: 'Rango' }].map((y) => <button key={y.id} type="button" aria-pressed={x.clave === y.id} onClick={() => poner({ ...x, clave: y.id, ...(y.id === 'rango' ? { desde: s.desde, hasta: s.hasta } : {}) })}>{y.texto}</button>)}</div>
      {(x.clave === 'rango' || (max && (max.espera > 0 || max.posible > 0))) && <div className="rg-campos">
        {x.clave === 'rango' && <><label>Desde<input type="date" value={x.desde} max={x.hasta} onChange={(e) => e.target.value && poner({ ...x, desde: e.target.value, hasta: e.target.value > x.hasta ? e.target.value : x.hasta })} /></label><label>Hasta<input type="date" value={x.hasta} min={x.desde} onChange={(e) => e.target.value && e.target.value >= x.desde && poner({ ...x, hasta: e.target.value })} /></label></>}
        {max && max.espera > 0 && campo(`Calidad libera, ${t ? 't' : 'kg'}`, 'libera', max.espera, `Todo: ${kg(max.espera)}`)}{max && max.posible > 0 && campo(`El pedido sin especificar acepta, ${t ? 't' : 'kg'}`, 'acepta', max.posible, '0')}
      </div>}
      {r && r.acumulado > 0 && <dl aria-live="polite"><Linea t="Se debe hasta esa fecha">{kg(r.acumulado)}{r.anterior > 0 && <small className="ri-bajo">{kg(r.anterior)} ya vencidos o de antes</small>}</Linea><Linea t="Preparado para pedidos definidos">{kg(r.preparado)}</Linea><Linea t="Ya existe: falta envasar">{kg(r.envasar)}</Linea><Linea t="Se usa de lo que liberaría Calidad" tono={r.liberado > 0 ? 'atencion' : undefined}>{kg(r.liberado)}</Linea><Linea t={<strong>Hay que producir</strong>} tono={r.requerida > 0 ? 'alerta' : undefined}>{kg(r.requerida)}<small className="ri-bajo">{r.plan === null ? 'No se pudo leer el plan' : `El plan trae antes de cada entrega: ${kg(r.plan.aTiempo)}. Sin cubrir a tiempo: ${kg(r.brecha)}`}</small></Linea>
        {r.sinEspecificar > 0 && <><Linea t="Del pedido sin especificar, sin cubrir" tono="atencion">{kg(r.sinCubrir)}<small className="ri-bajo">Va aparte: no se sabe qué producir</small></Linea><Linea t="Quedaría libre para otros">{kg(r.libre)}</Linea></>}</dl>}
    </Caja>
  );
}

/** Las clases y presentaciones que hay o que alguien pide. */
const opciones = (v: TerminadosVista, id: string, k: 'clase' | 'presentacion' | 'lugar') => { const ls = v.fichas.filter((l) => !id || l.base === id), es = v.filas.filter((f) => !id || f.id === id).flatMap((f) => f.entregas); return [...new Set(k === 'lugar' ? ls.map((l) => l.donde) : k === 'clase' ? [...ls.map((l) => l.clase), ...es.flatMap((e) => (e.definido ? [e.clase] : []))] : [...ls.map((l) => l.presentacion), ...es.flatMap((e) => e.presentacion ?? [])])].sort((a, b) => a.localeCompare(b, 'es', { numeric: true })); };
function Filtros({ v, id, x, poner, kg }: { v: TerminadosVista; id: string; x: FiltroPT; poner: (x: FiltroPT) => void; kg: Kg }) {
  const xs = lotesPT(v, id, x), hay = filtrosPT(x).length > 0;
  const elegir = (t: string, k: 'clase' | 'presentacion' | 'lugar') => { const ops = [...new Set([...opciones(v, id, k), x[k]])].filter(Boolean); return ops.length > 1 || x[k] ? <label className="ri-elegir">{t}<select value={x[k]} onChange={(e) => poner({ ...x, [k]: e.target.value })}><option value="">Todas</option>{ops.map((o) => <option key={o} value={o}>{o}</option>)}</select></label> : null; };
  return (
    <div className="ri-filtros">{elegir('Clase', 'clase')}{elegir('Presentación', 'presentacion')}{elegir('Ubicación', 'lugar')}<label className="ri-elegir">Calidad y reservas<select value={x.estado} onChange={(e) => poner({ ...x, estado: e.target.value })}>{ESTADOS_PT.map((o) => <option key={o.id} value={o.id}>{o.texto}</option>)}</select></label>
      <p aria-live="polite">{hay ? 'En los lotes de este filtro' : 'En libros'}<strong>{kg(Math.round(xs.reduce((s, l) => s + l.kg, 0) * 1e6) / 1e6)}</strong><small>{n(xs.length, 'lote', 'lotes')}</small></p>{hay && <button type="button" className="boton secundario" onClick={() => poner(SIN_FILTRO_PT)}>Quitar filtros</button>}</div>
  );
}
const plano = (x: string) => x.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
/** Los que no tienen saldo ni pedidos no ocupan la barra: se buscan aquí. */
function Catalogo({ xs, elegir }: { xs: FilaPT[]; elegir: (id: string) => void }) {
  const [q, setQ] = useState(''), hay = plano(q.trim()).length > 1 ? xs.filter((f) => plano(`${f.nombre} ${f.catalogo ?? ''}`).includes(plano(q.trim()))).slice(0, 8) : [];
  return <div className="pt-catalogo"><label className="ri-elegir">Buscar en el catálogo<input type="search" value={q} placeholder="Otro producto terminado" onChange={(e) => setQ(e.target.value)} /></label><div aria-live="polite">{hay.map((f) => <button key={f.id} type="button" className="boton secundario" onClick={() => { setQ(''); elegir(f.id); }}>{f.nombre}{conActividad(f) ? '' : ', sin saldo ni pedidos'}</button>)}{plano(q.trim()).length > 1 && !hay.length && <p className="pg-vacio">Ningún terminado con ese nombre.</p>}</div></div>;
}

export interface InicialPT { producto: string; ver: VerPT; filtro: Partial<FiltroPT>; enT: boolean; tramo: TramoPT }
export default function TerminadosInv({ v, inicial, planta, compromisos }: { v: TerminadosVista; inicial: InicialPT; planta: string; compromisos: string }) {
  const [id, setId] = useState(inicial.producto), [ver, setVer] = useState<VerPT>(inicial.ver), [x, setX] = useState<FiltroPT>({ ...SIN_FILTRO_PT, ...inicial.filtro }), [t, setT] = useState(inicial.enT), [tramo, setTramo] = useState(inicial.tramo), [lote, setLote] = useState<string | null>(null), [aviso, setAviso] = useState(''), empresa = useEmpresa().nombre_corto, { refresh } = useRouter(), kg = formato(t), { vigencia, comprobar, reciente } = useVigencia(v.leido), retirado = vigencia === 'no';
  // Sin permiso, o con un conteo a ciegas, se vuelve a pedir la página: el servidor responde lo que hoy corresponde ver.
  useEffect(() => { if (retirado) { setLote(null); refresh(); } }, [retirado, refresh]);
  useEffect(() => { const antes = () => document.documentElement.toggleAttribute('data-ri-no-imprimir', !reciente()), despues = () => document.documentElement.removeAttribute('data-ri-no-imprimir'); window.addEventListener('beforeprint', antes); window.addEventListener('afterprint', despues); return () => { despues(); window.removeEventListener('beforeprint', antes); window.removeEventListener('afterprint', despues); }; }, [reciente]);
  if (vigencia !== 'si') return <Retirado vigencia={vigencia} reintentar={() => { void comprobar(); refresh(); }} />;
  const f = v.filas.find((y) => y.id === id) ?? null, elegibles = v.filas.filter((y) => y.id !== 'sin-producto'), activos = elegibles.filter((y) => conActividad(y) || y.id === id), parametros = (p: string, w: VerPT, enT: boolean, y: TramoPT, q: FiltroPT): Record<string, string> => ({ ...(p ? { producto: p } : {}), ...(w !== 'decisiones' || filtrosPT(q).length ? { ver: w } : {}), ...(q.clase ? { clase: q.clase } : {}), ...(q.presentacion ? { presentacion: q.presentacion } : {}), ...(q.lugar ? { lugar: q.lugar } : {}), ...(q.estado ? { calidad: q.estado } : {}), ...(enT ? { unidad: 't' } : {}), ...(y.clave !== tramoInicial(v.hoy).clave ? { tramo: y.clave } : {}), ...(y.clave === 'rango' ? { tdesde: y.desde, thasta: y.hasta } : {}), ...(y.libera !== null ? { libera: String(y.libera) } : {}), ...(y.acepta ? { acepta: String(y.acepta) } : {}) });
  // La dirección guarda producto, vista, filtros, unidad y plazo: al actualizar o volver se abre lo mismo.
  const anotar = (p: string, w: VerPT, enT: boolean, y: TramoPT, q: FiltroPT) => { const u = new URL(window.location.href); for (const k of ['producto', 'ver', 'unidad', 'tramo', 'tdesde', 'thasta', 'libera', 'acepta', 'clase', 'presentacion', 'lugar', 'calidad']) u.searchParams.delete(k); for (const [k, z] of Object.entries(parametros(p, w, enT, y, q))) u.searchParams.set(k, z); window.history.replaceState(null, '', u); };
  const ir: Ir = (y) => {
    const p = y.id ?? id, w = y.ver ?? ver, otro = p !== id, sirve = (z: string, k: 'clase' | 'presentacion' | 'lugar') => (opciones(v, p, k).includes(z) ? z : ''), plazo = otro ? { ...tramo, libera: null, acepta: 0 } : tramo;
    // Al cambiar de producto se van los filtros que no existen en el nuevo; los demás siguen.
    const q = y.filtro ? { ...SIN_FILTRO_PT, ...y.filtro } : otro ? { estado: x.estado, clase: sirve(x.clase, 'clase'), presentacion: sirve(x.presentacion, 'presentacion'), lugar: sirve(x.lugar, 'lugar') } : x;
    setId(p); setVer(w); setTramo(plazo); setX(q); anotar(p, w, t, plazo, q);
    if (y.filtro || (y.ver && y.id !== undefined)) requestAnimationFrame(() => document.getElementById('pt-vista')?.scrollIntoView({ block: 'start' }));
  };
  const unidad = (enT: boolean) => { setT(enT); anotar(id, ver, enT, tramo, x); }, plazo = (y: TramoPT) => { setTramo(y); anotar(id, ver, t, y, x); }, filtrar = (y: FiltroPT) => { setX(y); anotar(id, ver, t, tramo, y); }, filtros = filtrosPT(x).join(', '), p: Pinta = { kg, t, ir }, xs = tablasPT(v, ver, f?.id ?? '', x, tramo);
  const conPermiso = async (que: string, hacer: () => void) => { setAviso(''); if (await comprobar()) hacer(); else setAviso(`No se ${que}: el servidor no confirmó su acceso.`); };
  const bajar = () => { const a = document.createElement('a'); a.href = `/inicio/excel/terminados?${new URLSearchParams(parametros(f?.id === 'sin-producto' ? '' : f?.id ?? '', ver, t, tramo, x))}`; a.download = ''; a.click(); };
  return (
    <AbrirLote value={setLote}><div className="ri ma pt">
      <div className="ri-estado">
        <p><strong>Libros al {fechaHoraBo(v.corte)}</strong>, hora de Bolivia, planta {planta}. El mismo cálculo del Resumen y de Compromisos. {v.sinLeer.length > 0 ? <span className="pg-rojo">Fuentes sin leer: {v.sinLeer.join(', ')}.</span> : 'Sus fuentes se leyeron completas.'}</p>
        <div className="ri-botones"><div className="ri-unidad" role="group" aria-label="Unidad"><button type="button" aria-pressed={!t} onClick={() => unidad(false)}>kg</button><button type="button" aria-pressed={t} onClick={() => unidad(true)}>t</button></div><Link className="boton secundario" href={compromisos}>Compromisos</Link><button type="button" className="boton secundario" onClick={() => conPermiso('bajó', bajar)}>Bajar Excel</button><button type="button" className="boton secundario" onClick={() => conPermiso('imprimió', () => window.print())}>Imprimir</button></div>
      </div>
      {aviso && <p className="aviso-alerta" role="alert">{aviso}</p>}
      <p className="ri-impreso">{empresa}, planta {planta}. Terminados, {nombreVerPT(ver)}. {f?.nombre ?? 'Todos los productos'}. {ver === 'proyeccion' ? `Plazo: ${textoTramoPT(v, tramo)}. ` : ''}{filtros ? `Filtros: ${filtros}. ` : ''}Libros al {fechaHoraBo(v.corte)}, hora de Bolivia, en {t ? 'toneladas' : 'kilos'}. {v.sinLeer.length ? `Fuentes sin leer: ${v.sinLeer.join(', ')}. ` : ''}No reemplaza un conteo ni un dictamen. Uso de Gerencia.</p>
      <div className="ma-elegir" role="group" aria-label="Producto">{[{ id: '', nombre: 'Todos los productos' }, ...activos].map((y) => <button key={y.id} type="button" aria-pressed={(f?.id ?? '') === y.id} onClick={() => ir({ id: y.id })}>{y.nombre}</button>)}</div>
      <label className="ri-elegir ri-seccion">Producto<select value={f?.id ?? ''} onChange={(e) => ir({ id: e.target.value })}><option value="">Todos los productos</option>{activos.map((y) => <option key={y.id} value={y.id}>{y.nombre}</option>)}</select></label>
      {elegibles.length > activos.length && <Catalogo xs={elegibles} elegir={(y) => ir({ id: y })} />}
      {f && <Producto f={f} {...p} />}
      <div id="pt-vista" className="ri-guia"><div className="pc-accesos ri-detalles" role="group" aria-label="Vistas de Terminados">{VER_PT.map((y) => <button key={y.id} type="button" aria-pressed={ver === y.id} onClick={() => ir({ ver: y.id })}>{y.texto}</button>)}</div></div>
      <label className="ri-elegir ri-seccion">Vista<select value={ver} onChange={(e) => ir({ ver: e.target.value as VerPT })}>{VER_PT.map((y) => <option key={y.id} value={y.id}>{y.texto}</option>)}</select></label>
      {f && !conActividad(f) && <p className="pg-vacio" role="status">{f.nombre} no tiene saldo en libros{f.falta ? ' ni pedidos abiertos' : '. No se pudieron leer los pedidos'}.</p>}
      {ver === 'decisiones' && !f && <Tarjetas fs={activos} {...p} />}
      {ver === 'decisiones' && f && <Cuenta f={f} {...p} />}
      {ver === 'proyeccion' && <Probar key={`${id}|${t}`} v={v} f={f} x={tramo} poner={plazo} {...p} />}
      {ver !== 'decisiones' && <Filtros v={v} id={f?.id ?? ''} x={x} poner={filtrar} kg={kg} />}
      {ver === 'decisiones' && filtros && <div className="ri-filtros"><p role="status">Filtros activos en las otras vistas y en el Excel: {filtros}. Las decisiones son del producto entero.</p><button type="button" className="boton secundario" onClick={() => filtrar(SIN_FILTRO_PT)}>Quitar filtros</button></div>}
      {xs.map((y) => <div key={y.id} className="ma-tabla"><Cuadro x={y} {...p} /></div>)}
      {v.negativos > 0 && !f && (ver === 'decisiones' || ver === 'existencias') && <p className="aviso-alerta">{n(v.negativos, 'lote tiene', 'lotes tienen')} saldo negativo por corregir y no entra en estos kilos.</p>}
      <Ficha f={v.fichas.find((y) => y.id === lote) ?? null} kg={kg} planta={planta} cerrar={() => setLote(null)} sinCosto />
    </div></AbrirLote>
  );
}
