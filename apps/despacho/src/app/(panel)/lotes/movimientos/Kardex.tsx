'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { Fragment, useEffect, useMemo, useRef, useState, useTransition } from 'react';
import { kg } from '@/lib/almacenes';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ESTADO_JORNADA } from '@/lib/inventarioV22';
import { MODOS_KARDEX, PERIODOS, SIN_FILTROS, alcanceK, armarKardex, consultaK, lugarK, metodoK, nombreLugarK, origenK, periodoDe, rangoK, signoK, type DatosKardex, type EntradaK, type FiltrosV22, type PeticionK } from '@/lib/kardexV22';
import { Titulo } from '../../almacen/v22/Marco';

const VOLVER: Record<string, [string, string]> = { existencias: ['← Volver a existencias', '/almacen/existencias'], operaciones: ['← Volver a Operaciones internas', '/almacen/movimientos?op=historial'], carga: ['← Volver a la carga', '/almacen?ver=historial'], inventario: ['← Conciliación', '/almacen/inventario?ver=conciliacion'] };
const cifra = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 }).replace('-', '−'), monto = (n: number) => (n ? cifra(n) : '—');
const dia = (d: string) => fechaBo(`${d}T12:00:00Z`), hora = (iso: string) => fechaHoraBo(iso).replace(' ', ' · ');
const POSICION = 'v22:kardex';

export default function Kardex({ q0, hoy, productos, d, error }: { q0: PeticionK; hoy: string; productos: { id: string; nombre: string }[]; d: DatosKardex | null; error: string | null }) {
  const router = useRouter(), [lee, leer] = useTransition(), [f, setF] = useState<FiltrosV22>(q0.f), [mas, setMas] = useState(!!(q0.f.lote || q0.f.lugar || q0.f.operacion || q0.f.documento || q0.f.op)), [aviso, setAviso] = useState(''), [ver, setVer] = useState<EntradaK | null>(null), [libre, setLibre] = useState(false);
  const [desde, setDesde] = useState(q0.desde), [hasta, setHasta] = useState(q0.hasta), k = useMemo(() => (d ? armarKardex(d, f) : null), [d, f]), q: PeticionK = { ...q0, f }, dir = consultaK(q), dlg = useRef<HTMLDialogElement>(null);
  // La dirección guarda los filtros: volver desde el documento encuentra la misma consulta y la misma altura.
  useEffect(() => { if (q0.producto) try { history.replaceState(history.state, '', `/lotes/movimientos?${dir}`); } catch { /* comodidad */ } }, [dir, q0.producto]);
  useEffect(() => { try { const g = JSON.parse(sessionStorage.getItem(POSICION) ?? 'null') as { dir: string; y: number } | null; if (g?.dir === dir) { sessionStorage.removeItem(POSICION); requestAnimationFrame(() => window.scrollTo(0, g.y)); } } catch { /* comodidad */ } }, []); // eslint-disable-line react-hooks/exhaustive-deps -- una sola vez, al abrir
  useEffect(() => { if (ver) dlg.current?.showModal(); else dlg.current?.close(); }, [ver]);
  const guardar = () => { try { sessionStorage.setItem(POSICION, JSON.stringify({ dir, y: window.scrollY })); } catch { /* comodidad */ } };
  const ir = (c: Partial<PeticionK>) => leer(() => router.replace(`/lotes/movimientos?${consultaK({ ...q, ...c })}`, { scroll: false }));
  const fechas = (a: string, b: string) => { setDesde(a); setHasta(b); setLibre(true); if (a && b && a <= b && b <= hoy) ir({ desde: a, hasta: b }); };
  const modo = (i: 0 | 1 | 2) => { if (!d) return; const n = { ...f, modo: i }, o = armarKardex(d, { ...SIN_FILTROS, modo: i }); let quito = false; if (n.lote && !o.lotes.includes(n.lote)) { n.lote = ''; quito = true; } if (n.lugar && !o.lugares.includes(n.lugar)) { n.lugar = ''; quito = true; } setAviso(quito ? 'Se retiró un filtro incompatible con esta presentación.' : ''); setF(n); };
  const mal = !desde || !hasta || desde > hasta || hasta > hoy, resalta = !!(f.operacion || f.documento.trim() || f.op), vuelve = VOLVER[q0.de], negativo = !!k && (k.inicial < -0.05 || !!k.negativa), op = f.op && k?.entradas.find((e) => e.resaltada)?.ref;
  const conocido = productos.some((p) => p.id === q0.producto), lotes = k && f.lote && !k.lotes.includes(f.lote) ? [f.lote, ...k.lotes] : k?.lotes ?? [], lugares = k && f.lugar && !k.lugares.includes(f.lugar) ? [f.lugar, ...k.lugares] : k?.lugares ?? [];
  const Linea = ({ t, a, b, c, cl }: { t: string; a: string; b: string; c: string; cl: string }) => <div className={`kr ${cl}`}><b>{t}</b><span>{a}</span><span>{b}</span><strong>{c}</strong></div>;
  return (<><Titulo texto="Kardex" /><div id="v22-panel"><article className="kb" aria-busy={lee}>
    <div className="kbase"><label>Producto<select value={q0.producto} onChange={(e) => ir({ producto: e.target.value, f: SIN_FILTROS, de: '' })}>{!conocido && d && <option value={q0.producto}>{d.producto}</option>}{productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
      <label>Período<select value={libre ? 'Personalizado' : periodoDe(q0.desde, q0.hasta, hoy)} onChange={(e) => { const r = rangoK(e.target.value, hoy); if (r) ir({ desde: r[0], hasta: r[1] }); else setLibre(true); }}>{[...PERIODOS, 'Personalizado'].map((p) => <option key={p}>{p}</option>)}</select></label>
      <label>Desde<input type="date" value={desde} max={hoy} onChange={(e) => fechas(e.target.value, hasta)} /></label><label>Hasta<input type="date" value={hasta} max={hoy} onChange={(e) => fechas(desde, e.target.value)} /></label>
      <button type="button" aria-expanded={mas} onClick={() => setMas(!mas)}>{mas ? 'Ocultar filtros −' : 'Más filtros ＋'}</button></div>
    {mas && k && d && <div id="v22-advanced"><div className="grid"><label>Lote<select value={f.lote} onChange={(e) => setF({ ...f, lote: e.target.value })}><option value="">Todos los lotes</option>{lotes.map((l) => <option key={l}>{l}</option>)}</select></label>
      <label>Ubicación<select value={f.lugar} onChange={(e) => setF({ ...f, lugar: e.target.value })}><option value="">Todo el almacén</option>{lugares.map((l) => <option key={l} value={l}>{nombreLugarK(d, l)}</option>)}</select></label>
      <label>Resaltar operación<select value={f.operacion} onChange={(e) => setF({ ...f, operacion: e.target.value, op: '' })}><option value="">Todas</option>{k.tipos.map((t) => <option key={t}>{t}</option>)}</select></label>
      <label>Resaltar documento<input type="search" value={f.op ? op || 'Fuera del período' : f.documento} maxLength={60} placeholder="Ej. TR-3F2A9C" onChange={(e) => setF({ ...f, documento: e.target.value, op: '' })} /></label></div>
      <div className="row"><small className="grow">El resaltado conserva todos los movimientos del período.</small><button type="button" onClick={() => { setF({ ...SIN_FILTROS, modo: f.modo }); setAviso(''); }}>Limpiar filtros</button></div></div>}
    {k && d && !mal && !error && <><div className="mbar"><div id="v22-modes" role="group" aria-label="Presentación">{MODOS_KARDEX.map((m, i) => <button type="button" key={m} aria-pressed={f.modo === i} className={f.modo === i ? 'active' : ''} disabled={i > 0 && !k.modos.includes(i)} onClick={() => modo(i as 0 | 1 | 2)}>{m}</button>)}</div>
      {k.hay && <span className={`checkK${k.diferencia || negativo ? ' alertK' : ''}`} role="status">{k.diferencia ? `Revisar diferencia · ${kg(k.diferencia)}` : negativo ? 'Saldo negativo detectado' : '✓ Saldo en libros conciliado'}</span>}</div>
      <small id="v22-changeK" role="status">{aviso}</small></>}
    {vuelve && <Link className="bt" id="v22-backStock" href={vuelve[1]}>{vuelve[0]}</Link>}
    <div>{error ? <div className="fallo" role="alert">{error}</div> : mal ? <p className="hint warn">Elija un intervalo válido hasta el {dia(hoy)}.</p> : !productos.length && !d ? <p className="hint">Todavía no hay lotes registrados.</p> : !k || !d ? null : !k.hay ? <p className="hint warn">Sin registros para esa combinación de lote y ubicación.</p> : (<>
      <details className="helpL"><summary>Verificación física y documentos</summary><p>{d.acta ? `Última acta del producto · ${d.acta.codigo} · ${ESTADO_JORNADA[d.acta.estado]} · ${hora(d.acta.corte)}. Confirme el alcance en Historial.` : 'Sin acta física para este producto.'}</p><p>{k.sinDato ? `${k.sinDato} ${k.sinDato === 1 ? 'registro' : 'registros'} con estimaciones o datos incompletos.` : 'Referencias y responsables presentes.'} El saldo en libros no acredita un conteo físico.</p></details>
      <div className="row ktitle"><div className="grow"><h2>{d.producto} · kg</h2><small>{alcanceK(d, f)} · {dia(q0.desde)} al {dia(q0.hasta)} · Bolivia</small></div><a className="bt" href={`/lotes/movimientos/producto?${dir}&formato=excel`}>Excel</a><a className="bt" target="_blank" rel="noreferrer" href={`/lotes/movimientos/producto?${dir}`}>PDF / Imprimir</a></div>
      {d.ocultos > 0 && <p className="hint warn">{d.ocultos} {d.ocultos === 1 ? 'lote está' : 'lotes están'} en conteo y no se {d.ocultos === 1 ? 'incluye' : 'incluyen'} hasta cerrarlo.</p>}
      {resalta && <p className="hint warn">{k.coincidencias} {k.coincidencias === 1 ? 'coincidencia' : 'coincidencias'} · {[f.operacion, f.documento.trim(), op].filter(Boolean).join(' / ') || 'Documento fuera del período'} · Se mantiene el saldo del período.</p>}
      {negativo && <p className="hint alertK">Saldo negativo desde {k.inicial < -0.05 ? 'la apertura' : `${k.negativa!.ref} · ${hora(k.negativa!.en)}`}. Revise los movimientos anteriores.</p>}
      <div className="ktable"><div className="kr kh"><span>Fecha y hora</span><span>Movimiento / Documento</span><span>Lote</span><span>Ingresos</span><span>Egresos</span><span>Saldo</span></div>
        <Linea t="Saldo inicial" a="—" b="—" c={cifra(k.inicial)} cl="ko" />
        {k.entradas.map((e) => <details key={e.clave} className={e.saldo < -0.05 ? 'neg' : e.resaltada ? 'found' : undefined} open={e.resaltada && !!q0.de || undefined}><summary className="kr"><span>{hora(e.en)}</span><span><b>{e.etiqueta}</b><small><button type="button" className="docBtn" aria-label={`Abrir documento ${e.ref}`} onClick={(x) => { x.preventDefault(); x.stopPropagation(); setVer(e); }}>{e.ref}</button>　⌄</small></span><span>{e.lotes}</span><span className="plus">{monto(Math.max(e.q, 0))}</span><span className="minus">{monto(Math.max(-e.q, 0))}</span><strong>{cifra(e.saldo)}</strong></summary>
          <div className="kdetail">{e.detalle}<br /><small>{[metodoK(e.lineas[0]!), e.lineas[0]!.por ?? 'Responsable sin dato', e.lineas[0]!.motivo, fechaHoraBo(e.en).slice(11)].filter(Boolean).join(' · ')}</small></div></details>)}
        {!k.entradas.length && <p className="hint">Sin movimientos en el período. Se conserva la apertura.</p>}
        <Linea t="Totales y saldo final" a={cifra(k.ingresos)} b={cifra(k.egresos)} c={cifra(k.final)} cl="kf" /></div>
      <details open={!!k.diferencia || undefined}><summary className="summaryK">Comparar con Existencias · {dia(q0.hasta)}　⌄</summary><div className="compare"><div>Saldo Kardex<b>{kg(k.final)}</b></div><div>Existencias al corte<b>{kg(k.final - k.diferencia)}</b></div><div>Diferencia<b>{kg(k.diferencia)}</b></div></div><small>Saldo de Existencias menos los movimientos posteriores al corte. La coincidencia es documental y no acredita conteo físico.</small></details>
      <p className="knote">El saldo de almacén excluye entregas pendientes y camiones en patio. Abra una fila para ver su origen y destino.</p></>)}</div>
    <dialog ref={dlg} id="v22-documento" aria-label="Documento de origen" onClose={() => setVer(null)}>{ver && d && (() => { const l = ver.lineas[0]!, o = origenK(l, ver.ref), notas = [...new Set(ver.lineas.flatMap((x) => [x.motivo, x.op_documento].filter((y): y is string => !!y)))], apr = [...new Set(ver.lineas.map((x) => x.aprobo).filter(Boolean))].join(' / '); return (<>
      <div className="row"><h2 className="grow">{ver.ref}</h2><button type="button" onClick={() => setVer(null)}>Cerrar</button></div><p>{ver.tipo} · {d.producto}</p>
      <div className="hint">Hora efectiva · {hora(ver.en)}<br />Registro · {hora(l.registrado)}<br />Responsable · {l.por ?? 'Sin dato'}{apr && <><br />Aprobó · {apr}</>}</div>
      {ver.lineas.map((x, i) => <div className="line" key={`${x.id}${i}`}><div><b>{x.codigo}</b><br />{nombreLugarK(d, lugarK(x))}<br /><small>{metodoK(x)}</small></div><strong>{signoK(Number(x.kg))}</strong></div>)}
      <details className="helpL" open><summary>Origen · {o.texto}</summary>{notas.map((x, i) => <Fragment key={i}><p>{x}</p></Fragment>)}<Link className="bt" href={o.href} onClick={guardar}>Abrir documento</Link></details></>); })()}</dialog>
  </article></div></>);
}
