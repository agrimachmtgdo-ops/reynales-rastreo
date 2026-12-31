'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { Fragment, useCallback, useEffect, useState, useTransition, type FormEvent, type ReactNode } from 'react';
import { kg } from '@/lib/almacenes';
import { leerKilos, leerParciales, nombreEnvase } from '@/lib/almacenesV22';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { ESTADO_JORNADA, METODO_CONTADO, TIPO_JORNADA, enlaceSilo, opuestas, porProductoContado, razonReconteo, resuelta, signoKg, textoCasoSilo, type FilaJornada, type Jornada, type JornadaResumen, type LugarContable, type PanelInventario } from '@/lib/inventarioV22';
import { llamar } from '../v22/accion';
import { Titulo, nuevoUid, useMarco } from '../v22/Marco';
import { Pestanas } from '../v22/piezas';

const VISTAS = ['conteo', 'conciliacion', 'ajustes', 'historial'] as const;
type Vista = (typeof VISTAS)[number];
const KG_ENVASE: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200 };
const Fila = ({ children, accion }: { children: ReactNode; accion: ReactNode }) => <div className="line"><div>{children}</div>{accion}</div>;
const Rotulo = ({ f }: { f: FilaJornada }) => <><b>{f.producto}</b><small>{f.codigo} · {f.lugar}</small></>;
const clave = (l: LugarContable) => l.silo_id ? `silo:${l.silo_id}` : `${l.lote_id}|${l.sector_id ?? ''}`;

export default function Inventario({ inicial, d, j, productos, error }: { inicial: string; d: PanelInventario | null; j: Jornada | null; productos: { id: string; nombre: string }[]; error: string | null }) {
  const [vista, setVista] = useState<Vista>(VISTAS.find((v) => v === inicial) ?? (j?.estado === 'en_conciliacion' && d?.ve_libros ? 'conciliacion' : 'conteo')), [contando, setContando] = useState<string | null>(null), [pide, setPide] = useState<string | null>(null), [foco, setFoco] = useState('');
  const { avisar, preguntar } = useMarco(), router = useRouter(), [leyendo, leer] = useTransition();
  const ir = useCallback((v: Vista, mensaje = '') => { setVista(v); setContando(null); setPide(null); avisar(mensaje); window.scrollTo(0, 0); try { history.replaceState(null, '', `/almacen/inventario?ver=${v}`); } catch { /* comodidad */ } }, [avisar]);
  const refrescar = () => leer(() => router.refresh());
  const fila = j?.filas.find((f) => f.id === contando), solicitud = j?.filas.find((f) => f.id === pide);
  const p: Comun | null = d ? { d, j, ir, refrescar, contar: (f) => { setFoco(f.producto_id); setContando(f.id); avisar(''); window.scrollTo(0, 0); }, pedir: (f) => { setFoco(f.producto_id); setPide(f.id); avisar(''); window.scrollTo(0, 0); }, foco, leyendo } : null;
  return (<>
    <Titulo texto="Inventario físico">{!fila && d?.ve_libros && <Link className="bt" href="/almacen/existencias/harina">Conciliar harina</Link>}</Titulo>
    <div id="v22-panel"><div id="v22-inventario">
      {error && <div className="fallo" role="alert">{error}</div>}
      {p && j && fila ? <Captura key={fila.id} j={j} f={fila} nombre={p.d.nombre} volver={() => setContando(null)} hecho={() => { refrescar(); setContando(null); avisar('Lectura guardada.'); }} />
        : p && (<>
          <Pestanas clase="" etiqueta="Inventario físico" valor={vista} poner={(v) => { ir(v as Vista); refrescar(); }} opciones={[{ id: 'conteo', nombre: 'Conteo' }, { id: 'conciliacion', nombre: 'Conciliación' }, { id: 'ajustes', nombre: 'Ajustes' }, { id: 'historial', nombre: 'Historial' }]} />
          {vista === 'historial' ? <Historial {...p} /> : vista === 'conteo' ? (!j ? <Nueva {...p} /> : j.estado === 'en_conteo' ? <EnConteo {...p} j={j} productos={productos} />
            : <article><Fila accion={d!.ve_libros ? <button type="button" className="main" onClick={() => ir('conciliacion')}>Revisar diferencias</button> : <span className="tag">{ESTADO_JORNADA[j.estado]}</span>}><b>{j.codigo} · Conteo cerrado</b></Fila><p>{d!.ve_libros ? 'Finalice la conciliación o archive los pendientes para iniciar otra jornada.' : 'La comparación la revisan Producción, Gerencia y el administrador.'}</p>{!d!.ve_libros && <Recontables {...p} j={j} />}</article>)
            : !j ? <article><h2>Sin jornada registrada</h2><button type="button" className="main" onClick={() => ir('conteo')}>Ir a Conteo</button></article>
              : !d!.ve_libros ? <article>La comparación y los ajustes los revisan Producción, Gerencia y el administrador. <button type="button" onClick={() => ir('conteo')}>Ir a Conteo</button></article>
                : j.estado === 'en_conteo' ? <article>La comparación se habilita al cerrar el conteo. <button type="button" onClick={() => ir('conteo')}>Continuar</button></article>
                  : vista === 'ajustes' ? <Ajustes {...p} j={j} /> : solicitud ? <Solicitud key={solicitud.id} f={solicitud} volver={() => setPide(null)} hecho={() => { refrescar(); ir('ajustes', 'Solicitud enviada. La resuelve otra persona con perfil de Gerencia o administrador.'); }} /> : <Conciliar {...p} j={j} preguntar={preguntar} />}
        </>)}
    </div></div>
  </>);
}
interface Comun { d: PanelInventario; j: Jornada | null; ir: (v: Vista, m?: string) => void; refrescar: () => void; contar: (f: FilaJornada) => void; pedir: (f: FilaJornada) => void; foco: string; leyendo: boolean }

// ─── Conteo ───────────────────────────────────────────────────────────────────────────────────────────────────────
function Nueva({ d, ir, refrescar }: Comun) {
  const { preguntar, avisar } = useMarco(), [uid] = useState(nuevoUid), [tipo, setTipo] = useState('parcial'), [fuera, setFuera] = useState<string[]>([]), [pres, setPres] = useState('');
  const conteo = new Map<string, [string, number]>(); for (const l of d.lugares) conteo.set(l.producto_id ?? l.producto, [l.producto, (conteo.get(l.producto_id ?? l.producto)?.[1] ?? 0) + 1]);
  const prods = [...conteo].sort((a, b) => b[1][1] - a[1][1] || a[1][0].localeCompare(b[1][0], 'es')), [prod, setProd] = useState(prods[0]?.[0] ?? ''), general = tipo === 'general';
  if (!d.ve_libros) return <article><h2>Sin jornada abierta</h2><p>La jornada la abre Producción, Gerencia o el administrador. Cuando esté abierta podrá registrar aquí su conteo.</p></article>;
  const hay = d.lugares.filter((l) => general || ((!prod || (l.producto_id ?? l.producto) === prod) && (!pres || (pres === 'granel') === (l.presentacion === 'granel')))), van = hay.filter((l) => general || !fuera.includes(clave(l)));
  const cambiar = (f: () => void) => { f(); setFuera([]); };
  const abrir = () => {
    if (!van.length) return avisar('Seleccione al menos un lote.');
    preguntar({ titulo: 'Iniciar jornada', boton: 'Iniciar jornada', cuerpo: <><p>{van.length} {van.length === 1 ? 'ubicación' : 'ubicaciones'} en el alcance. El corte se fija ahora, en hora de Bolivia.</p>{d.en_curso.length > 0 && <div className="hint warn"><b>Revisar antes del corte</b>{d.en_curso.map((x, i) => <Fragment key={i}><br />{x.texto}</Fragment>)}<br />Se excluyen las entregas pendientes y lo ya descontado en patio. Se cuentan los apartados que siguen en nave.</div>}</>,
      alAceptar: async () => {
        const r = await llamar('alm_jornada_abrir', { p_datos: { uid, tipo, producto_id: general ? '' : prods.some(([id]) => id === prod && /^[0-9a-f-]{36}$/.test(id)) ? prod : '', presentacion: '', alcance: van.map((l) => (l.silo_id ? { silo_id: l.silo_id } : { lote_id: l.lote_id, sector_id: l.sector_id ?? '' })) } });
        if (!r.ok) return r.mensaje; refrescar(); ir('conteo', 'Jornada abierta. Las ubicaciones seleccionadas quedan protegidas hasta cerrar el conteo.');
      } });
  };
  return (<article><div className="row"><h2 className="grow">Nueva jornada</h2><span className="tag">Yacuiba · Corte al iniciar</span></div><p>Seleccione qué contar. El corte se fija al iniciar y protege solo las ubicaciones seleccionadas.</p>
    {d.corte_abierto && <div className="hint warn">Hay un conteo de corte abierto. <Link href="/almacen/inventario/corte">Ciérrelo primero</Link>.</div>}
    <div className="grid"><label>Tipo de inventario<select value={tipo} onChange={(e) => cambiar(() => setTipo(e.target.value))}><option value="parcial">Parcial</option><option value="general">General</option><option value="ciclico">Cíclico</option></select></label>
      <label>Producto<select value={prod} disabled={general} onChange={(e) => cambiar(() => setProd(e.target.value))}>{prods.map(([id, [n]]) => <option key={id} value={id}>{n}</option>)}<option value="">Todos</option></select></label>
      <label>Presentación<select value={pres} disabled={general} onChange={(e) => cambiar(() => setPres(e.target.value))}><option value="">Todas</option><option value="granel">Granel</option><option value="envasado">Envasado</option></select></label></div>
    <div><h3>Ubicaciones y lotes · {hay.length}</h3>{hay.map((l) => { const c = clave(l); return <label className="mvCheck" key={c}><input type="checkbox" checked={general || !fuera.includes(c)} disabled={general} onChange={(e) => setFuera(e.target.checked ? fuera.filter((x) => x !== c) : [...fuera, c])} />{l.lugar} · {l.codigo} · {general || !prod ? `${l.producto} · ` : ''}{nombreEnvase(l.presentacion)}</label>; })}{!hay.length && 'Sin ubicaciones para esta combinación.'}</div>
    <details className="helpL"><summary>Operaciones en curso · {d.en_curso.length}</summary>{d.en_curso.length ? d.en_curso.map((x, i) => <p key={i}>{x.texto}</p>) : <p>Sin pendientes</p>}<p>Se excluyen entregas pendientes y camiones en patio. Los sacos apartados aún en nave se cuentan una sola vez.</p><Link className="bt" href="/almacen/movimientos">Operaciones internas</Link> <Link className="bt" href="/almacen">Preparación y carga</Link></details><hr />
    <div className="row"><small className="grow">Conteo sin saldos · Hora de Bolivia</small><button type="button" className="main" disabled={d.corte_abierto} onClick={abrir}>Iniciar jornada</button></div></article>);
}

function EnConteo({ d, j, ir, contar, refrescar, productos }: Comun & { j: Jornada; productos: { id: string; nombre: string }[] }) {
  const n = j.filas.filter((f) => f.contado).length, { preguntar, avisar } = useMarco(), [h, setH] = useState({ producto: productos[0]?.id ?? '', ref: '', lugar: '' }), [va, setVa] = useState(false);
  const cerrar = () => { if (n < j.filas.length) return avisar('Faltan registros. Una casilla vacía no equivale a cero.'); preguntar({ titulo: `Cerrar conteo · ${j.codigo}`, boton: 'Cerrar conteo', cuerpo: <p>Se habilita la comparación con los libros. Ningún saldo cambia.</p>, alAceptar: async () => { const r = await llamar('alm_jornada_cerrar_conteo', { p_id: j.id }); if (!r.ok) return r.mensaje; refrescar(); ir('conciliacion', 'Conteo cerrado. Ningún saldo cambió.'); } }); };
  const anular = () => preguntar({ titulo: `Anular jornada · ${j.codigo}`, boton: 'Anular jornada', cuerpo: <><p>Quedará en el historial sin modificar existencias.</p><label>Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></>, alAceptar: async (f) => { const r = await llamar('alm_jornada_terminar', { p_id: j.id, p_motivo: String(f.get('motivo')).trim() }); if (!r.ok) return r.mensaje; refrescar(); ir('historial', 'Jornada anulada. Las existencias no cambiaron.'); } });
  const agregar = async () => { if (!h.ref.trim() || !h.lugar.trim()) return avisar('Indique una referencia y ubicación nuevas.'); setVa(true); try { const r = await llamar('alm_hallazgo', { p_jornada: j.id, p_producto: h.producto, p_referencia: h.ref.trim(), p_lugar: h.lugar.trim() }); avisar(r.ok ? 'Hallazgo agregado a la lista.' : r.mensaje); if (r.ok) { setH({ ...h, ref: '', lugar: '' }); refrescar(); } } catch { avisar('No hay conexión. Revise la señal y pulse de nuevo.'); } finally { setVa(false); } };
  return (<article><Fila accion={<span className="tag">{n} de {j.filas.length} contados</span>}><h2>{j.codigo} · {TIPO_JORNADA[j.tipo]}</h2></Fila><p>Corte {fechaHoraBo(j.corte)} · Registre cero solo si comprobó que está vacío.</p>
    {j.filas.map((f) => <Fila key={f.id} accion={f.contado && !f.conte_yo ? <span className="tag">Contado</span> : <button type="button" className={f.contado ? '' : 'main'} aria-label={`${f.contado ? 'Revisar' : 'Contar'} ${f.codigo} en ${f.lugar}`} onClick={() => contar(f)}>{f.contado ? 'Revisar' : 'Contar'}</button>}><Rotulo f={f} /></Fila>)}
    <details className="helpL"><summary>Producto encontrado fuera de la lista</summary><div className="grid"><label>Producto<select value={h.producto} onChange={(e) => setH({ ...h, producto: e.target.value })}>{productos.map((q) => <option key={q.id} value={q.id}>{q.nombre}</option>)}</select></label><label>Referencia o lote<input value={h.ref} maxLength={70} onChange={(e) => setH({ ...h, ref: e.target.value })} /></label><label>Ubicación<input value={h.lugar} maxLength={70} onChange={(e) => setH({ ...h, lugar: e.target.value })} /></label></div><button type="button" disabled={va} onClick={agregar}>Agregar hallazgo</button></details>
    {d.ve_libros && <><hr /><div className="row"><button type="button" onClick={anular}>Anular jornada</button><span className="grow" /><button type="button" className="main" onClick={cerrar}>Cerrar conteo</button></div></>}</article>);
}
/** Quien no ve libros puede hacer el reconteo independiente sin que se le muestre la diferencia. */
const Recontables = ({ j, contar }: Comun & { j: Jornada }) => { const f = j.filas.filter((x) => !x.conte_yo && !x.hallazgo); return f.length ? <><h3>Reconteo independiente</h3>{f.map((x) => <Fila key={x.id} accion={<button type="button" onClick={() => contar(x)}>Recontar</button>}><Rotulo f={x} /></Fila>)}</> : null; };

function Captura({ j, f, nombre, volver, hecho }: { j: Jornada; f: FilaJornada; nombre: string | null; volver: () => void; hecho: () => void }) {
  const otra = j.estado !== 'en_conteo', a = otra ? null : f.mia, granel = f.presentacion === 'granel', un = KG_ENVASE[f.presentacion] ?? 0, { avisar } = useMarco(), [uid] = useState(nuevoUid), [va, setVa] = useState(false);
  const metodos = granel ? ['balanza', 'volumetrico', 'visual', 'vacio'] : ['nominal', 'individual', 'vacio'];
  const [v, setV] = useState({ metodo: a?.metodo ?? metodos[0]!, n: a ? String(granel ? a.kg : a.completos ?? '') : '', parc: a?.parciales?.map((x) => String(x).replace('.', ',')).join('; ') ?? '', total: a && a.metodo === 'individual' ? String(a.kg) : '', resp: a?.respaldo ?? '' }), vacio = v.metodo === 'vacio';
  const n = leerKilos(v.n), parc = vacio || granel ? [] : leerParciales(v.parc), mal = parc == null || parc.some((x) => x >= un), pesado = leerKilos(v.total);
  const total = vacio ? 0 : mal || n == null ? null : granel ? n : v.metodo === 'individual' ? pesado : n * un + parc.reduce((t, x) => t + x, 0);
  async function guardar(e: FormEvent) {
    e.preventDefault(); if (va) return;
    if (total == null || !v.resp.trim() || (!granel && !vacio && !Number.isInteger(n))) return avisar('Revise los datos y el respaldo.');
    if (total === 0 && !vacio) return avisar('Si comprobó que está vacío, elija el método «Vacío comprobado».');
    setVa(true);
    try { const r = await llamar('alm_lectura', { p_datos: { uid, fila_id: f.id, metodo: v.metodo, respaldo: v.resp.trim(), ...(vacio ? {} : granel ? { kg: n } : { completos: n, parciales: parc, ...(v.metodo === 'individual' ? { kg: pesado } : {}) }) } }); if (r.ok) hecho(); else avisar(r.mensaje); } catch { avisar('No hay conexión. Lo escrito sigue aquí: pulse de nuevo, no se duplica.'); } finally { setVa(false); }
  }
  return (<article className="icap"><div className="row"><span className="tag">{otra ? 'Reconteo independiente' : 'Conteo sin saldos'}</span><small>{j.codigo}</small></div><h2>{f.producto}</h2><p>{f.lugar} · {f.codigo} · {f.hallazgo ? 'Hallazgo' : nombreEnvase(f.presentacion)}</p>
    <form onSubmit={guardar} noValidate><div className="grid"><label>Responsable<input readOnly value={nombre ?? 'Su usuario'} /></label>
      <label>Método<select value={v.metodo} onChange={(e) => setV({ ...v, metodo: e.target.value })}>{metodos.map((m) => <option key={m} value={m}>{METODO_CONTADO[m]}</option>)}</select></label>
      {!vacio && <label>{granel ? 'Cantidad (kg)' : 'Envases completos'}<input inputMode={granel ? 'decimal' : 'numeric'} autoComplete="off" value={v.n} onChange={(e) => setV({ ...v, n: e.target.value })} /></label>}
      {v.metodo === 'individual' && <label>Total pesado (kg)<input inputMode="decimal" autoComplete="off" value={v.total} onChange={(e) => setV({ ...v, total: e.target.value })} /></label>}</div>
      {!granel && !vacio && <label>Parciales en kg · separe con punto y coma<input placeholder="Ej. 12,5; 8" autoComplete="off" value={v.parc} onChange={(e) => setV({ ...v, parc: e.target.value })} /></label>}
      <label>Respaldo o referencia<input required maxLength={160} placeholder="Ticket, planilla o fundamento de la estimación" value={v.resp} onChange={(e) => setV({ ...v, resp: e.target.value })} /></label>
      <p aria-live="polite">{mal ? 'Revise los pesos parciales.' : total == null ? '' : `Total contado · ${kg(total)}`}</p><hr />
      <div className="row"><button type="button" onClick={volver}>Volver</button><span className="grow" /><button type="submit" className="main" disabled={va}>{va ? 'Guardando…' : 'Guardar lectura'}</button></div></form></article>);
}

// ─── Conciliación ─────────────────────────────────────────────────────────────────────────────────────────────────
const enlaceKardex = (f: FilaJornada, corte: string) => `/lotes/movimientos?${new URLSearchParams({ producto: f.producto_id, ...(f.hallazgo || !f.lote_id ? {} : { lote: f.codigo }), ...(f.silo_id ? { lugar: `silo:${f.silo_id}` } : f.sector_id ? { lugar: `sector:${f.sector_id}` } : {}), ...(f.operacion_id ? { operacion: f.operacion_id } : {}), desde: fechaBo(corte).split('/').reverse().join('-'), de: 'inventario' })}`;
function Conciliar({ d, j, ir, refrescar, contar, pedir, foco, preguntar }: Comun & { j: Jornada; preguntar: ReturnType<typeof useMarco>['preguntar'] }) {
  const [modo, setModo] = useState<'todo' | 'granel' | 'envasado'>('todo'), { avisar } = useMarco(), prods = porProductoContado(j.filas, modo), listo = j.filas.every(resuelta);
  const [abiertos, setAbiertos] = useState<string[]>(foco ? [foco] : prods.length === 1 ? [prods[0]!.id] : []);
  const terminar = () => { if (j.filas.some((f) => f.estado === 'Por aprobar')) return avisar('Resuelva las solicitudes pendientes antes de archivar.'); preguntar({ titulo: listo ? `Finalizar jornada · ${j.codigo}` : `Archivar con pendientes · ${j.codigo}`, boton: listo ? 'Finalizar jornada' : 'Archivar con pendientes', cuerpo: <p>{listo ? 'Se guarda el acta con todo resuelto.' : 'Se guardará el acta con pendientes, sin ajustar. Para resolverlos será necesario otro corte.'}</p>, alAceptar: async () => { const r = await llamar('alm_jornada_terminar', { p_id: j.id, p_motivo: null }); if (!r.ok) return r.mensaje; refrescar(); ir('historial', listo ? 'Jornada finalizada.' : 'Jornada archivada con pendientes. Las existencias no cambiaron.'); } }); };
  return (<article><Fila accion={<span className="tag">{ESTADO_JORNADA[j.estado]}</span>}><b>{j.codigo} · {fechaHoraBo(j.corte).replace(" ", " · ")}</b></Fila>
    <Pestanas clase="" etiqueta="Presentación" valor={modo} poner={(m) => setModo(m as typeof modo)} opciones={[{ id: 'todo', nombre: 'Consolidado' }, { id: 'granel', nombre: 'Granel' }, { id: 'envasado', nombre: 'Envasado' }]} />
    <small>Solo alcance contado · Diferencia = físico − libros al corte con registros tardíos. Los ajustes posteriores se muestran aparte.</small>
    <div className="igr ih"><b>Producto</b><b>Libros</b><b>Físico</b><b>Diferencia</b><b>Estado</b></div>
    {prods.map((p) => { const o = opuestas(j.filas.filter((f) => f.producto_id === p.id)); return (<details className="iprod" key={p.id} open={abiertos.includes(p.id)}>
      <summary className="igr" onClick={(e) => { e.preventDefault(); setAbiertos(abiertos.includes(p.id) ? abiertos.filter((x) => x !== p.id) : [...abiertos, p.id]); }}><b>▸ {p.nombre}</b><span data-n="Libros">{kg(p.libros)}</span><span data-n="Físico">{kg(p.fisico)}</span><b data-n="Diferencia">{signoKg(p.diferencia)}</b><span className={p.pendientes ? 'note' : 'tag'}>{p.pendientes ? `${p.pendientes} por revisar` : 'Resuelto'}</span></summary>
      {o && <Opuestas o={o} refrescar={refrescar} ir={ir} />}
      {p.filas.map((f) => <DetalleFila key={f.id} f={f} j={j} trabado={j.filas.some((x) => x.producto_id === f.producto_id && x.estado === 'Por aprobar')} contar={contar} pedir={pedir} refrescar={refrescar} />)}</details>); })}
    {!prods.length && <p>Sin registros para esta presentación.</p>}<hr />
    <div className="row"><button type="button" onClick={() => ir('historial')}>Ver acta</button><span className="grow" />{d.ve_libros && <button type="button" className="main" onClick={terminar}>{listo ? 'Finalizar jornada' : 'Archivar con pendientes'}</button>}</div></article>);
}
function Opuestas({ o, refrescar, ir }: { o: NonNullable<ReturnType<typeof opuestas>>; refrescar: () => void; ir: Comun['ir'] }) {
  const { preguntar, avisar } = useMarco(), [uid] = useState(nuevoUid), t = o.traslado;
  const verificar = () => { if (!t) return; if (!t.de.independiente || !t.a.independiente) return avisar('Recuente ambas ubicaciones con otra persona y una medición comprobable.');
    preguntar({ titulo: `Verificar traslado · ${t.de.codigo}`, boton: 'Confirmar traslado', cuerpo: <><p>{t.de.lugar} → {t.a.lugar} · {kg(Number(t.a.diferencia_kg))}</p><p>Solo si existe constancia del traslado. El saldo consolidado se conserva.</p><label>Referencia del traslado y justificación<input name="just" required minLength={5} maxLength={160} /></label></>,
      alAceptar: async (f) => { const r = await llamar('alm_traslado_verificado', { p_datos: { uid, fila_a: t.de.id, fila_b: t.a.id, justificacion: String(f.get('just')).trim() } }); if (!r.ok) return r.mensaje; refrescar(); ir('conciliacion', 'Traslado conciliado. No se generó ajuste.'); } }); };
  return <><div className="hint warn"><b>Ajuste individual bloqueado</b><br />Revise el origen de las diferencias opuestas. {t ? `Mismo lote · ${t.de.codigo} · ${kg(Number(t.a.diferencia_kg))} de ${t.de.lugar} a ${t.a.lugar}.` : 'Recuente y corrija el documento de origen. No se compensan lotes distintos.'}</div>{t && <div className="row act22"><button type="button" className="main" onClick={verificar}>Verificar traslado</button></div>}</>;
}
function DetalleFila({ f, j, trabado, contar, pedir, refrescar }: { f: FilaJornada; j: Jornada; trabado: boolean; contar: (f: FilaJornada) => void; pedir: (f: FilaJornada) => void; refrescar: () => void }) {
  const { avisar } = useMarco(), [va, setVa] = useState(false), libre = !resuelta(f) && f.estado !== 'Por aprobar', post = Number(f.posterior_n ?? 0), tarde = Number(f.tardio_n ?? 0), silos = !!f.varios_lotes && f.estado !== 'Conforme' && Math.abs(Number(f.diferencia_kg ?? 0)) > 0.05, envases = f.presentacion !== 'granel' && f.unidades != null && f.comparable_u != null && Number(f.diferencia_u ?? 0) !== 0;
  const reconocer = async () => { setVa(true); try { const r = await llamar('alm_tardios_reconocer', { p_fila: f.id }); avisar(r.ok ? 'Registros tardíos revisados.' : r.mensaje); if (r.ok) refrescar(); } catch { avisar('No hay conexión. Pulse de nuevo.'); } finally { setVa(false); } };
  return (<section className="il"><Fila accion={<span className="tag">{f.estado}</span>}><b>{f.codigo} · {f.lugar}</b></Fila>
    <p>Libros {kg(Number(f.comparable_kg ?? 0))} · Físico {kg(Number(f.kg ?? 0))} · {signoKg(Number(f.diferencia_kg ?? 0))} · {METODO_CONTADO[f.metodo ?? ''] ?? f.metodo}{envases ? ` · ${f.unidades} envases contados y ${f.comparable_u} en libros` : ''}</p>
    {f.resultado === 'trasladada' && <div className="hint">Traslado registrado sin cambio neto</div>}{f.resultado === 'aplicada' && <div className="hint">{f.ajuste?.referencia ? `${f.ajuste.referencia} · ` : ''}Diferencia aplicada una vez</div>}
    {f.hallazgo && <div className="hint warn">Identificar el lote y regularizar su documento de origen. Este hallazgo no genera stock.</div>}
    {tarde > 0 && <div className="hint">Cierre original {kg(Number(f.libros_kg ?? 0))} · Tardíos {signoKg(Number(f.tardio_kg ?? 0))} en {tarde} {tarde === 1 ? 'registro' : 'registros'}</div>}
    {post > 0 && libre && !f.varios_lotes && <div className="hint warn">Hubo movimientos posteriores al corte. Abra otro corte antes de ajustar.</div>}
    {f.estado === 'Restringido' && <div className="hint warn">Confirme la ubicación o la habilitación antes de regularizar.</div>}
    {f.estado === 'Verificar' && <div className="hint warn">La estimación visual requiere una medición independiente.</div>}
    {f.estado === 'Recontar' && <div className="hint">{razonReconteo(f)}</div>}
    {silos && <div className="hint">{textoCasoSilo(f.caso_silo)}</div>}
    {f.fuera_alcance && libre && <div className="hint warn">El lote también está en {f.fuera_alcance} y no se contó. Cuente todos sus lugares antes de regularizar.</div>}
    {f.ajuste?.estado === 'devuelta' && libre && <div className="hint">Solicitud devuelta · {f.ajuste.referencia}</div>}
    <details className="helpL"><summary>Respaldo y operaciones de origen</summary>{(f.lecturas ?? []).map((l, i) => <p key={i}>{l.por} · {fechaHoraBo(l.en)} · {l.respaldo} · {kg(l.kg)}</p>)}<p>Revise entregas, transferencias, consumos y cargas. El envasado pendiente debe conciliarse con Producción antes de reconocer diferencias.</p><Link className="bt" href="/almacen/movimientos">Operaciones internas</Link> <Link className="bt" href="/almacen">Preparación y carga</Link></details>
    <div className="row endL">{!f.hallazgo && <Link className="bt" href={enlaceKardex(f, j.corte)}>Kardex</Link>}
      {silos && <a className={libre ? 'bt main' : 'bt'} href={enlaceSilo(f)}>{f.caso_silo ? 'Ver caso en Silos' : 'Resolver en Silos'}</a>}
      {libre && !f.hallazgo && !post && !trabado && f.estado !== 'Resolver en Silos' && <button type="button" onClick={() => (f.conte_yo ? avisar('El reconteo lo hace una persona distinta de quien contó. Pídalo a otro equipo: lo registra en Inventario físico con su usuario.') : contar(f))}>Recontar</button>}
      {f.estado === 'Revisar corte' && <button type="button" className="main" disabled={va} onClick={reconocer}>Reconocer tardíos</button>}
      {f.estado === 'Investigar' && !post && !f.fuera_alcance && <button type="button" className="main" onClick={() => pedir(f)}>Solicitar ajuste</button>}</div></section>);
}

// ─── Ajustes ──────────────────────────────────────────────────────────────────────────────────────────────────────
function Solicitud({ f, volver, hecho }: { f: FilaJornada; volver: () => void; hecho: () => void }) {
  const [uid] = useState(nuevoUid), [v, setV] = useState({ causa: '', resp: '', ok: false }), [va, setVa] = useState(false), { avisar } = useMarco(), dif = Number(f.diferencia_kg ?? 0);
  async function enviar(e: FormEvent) { e.preventDefault(); if (va) return; if (!v.causa || !v.resp.trim()) return avisar('Complete el motivo y la causa.'); if (!v.ok) return avisar('Confirme que revisó los movimientos y descartó errores de origen.'); setVa(true);
    try { const r = await llamar('alm_ajuste_pedir', { p_datos: { uid, fila_id: f.id, causa: v.causa, respaldo: v.resp.trim(), revisado: 'true' } }); if (r.ok) hecho(); else avisar(r.mensaje); } catch { avisar('No hay conexión. Pulse de nuevo: no se duplica.'); } finally { setVa(false); } }
  return (<article className="icap"><h2>Solicitud de ajuste</h2><Rotulo f={f} /><p>Libros {kg(Number(f.comparable_kg ?? 0))} → Físico {kg(Number(f.kg ?? 0))} · {signoKg(dif)}</p><div className="hint">Las diferencias de producción, envasado, despacho o ubicación se corrigen en origen. Solo solicite el residual comprobado.</div>
    <form onSubmit={enviar} noValidate><label>Causa comprobada<select value={v.causa} onChange={(e) => setV({ ...v, causa: e.target.value })}><option value="">Seleccionar</option><option>Error de inventario inicial</option><option>{dif < 0 ? 'Merma documentada' : 'Sobrante comprobado'}</option></select></label>
      <label>Motivo y documento de respaldo<input required maxLength={160} value={v.resp} onChange={(e) => setV({ ...v, resp: e.target.value })} /></label><label className="mvCheck"><input type="checkbox" checked={v.ok} onChange={(e) => setV({ ...v, ok: e.target.checked })} />Revisé los movimientos y descarté errores de origen.</label><hr />
      <div className="row"><button type="button" onClick={volver}>Volver</button><button type="submit" className="main" disabled={va}>{va ? 'Enviando…' : 'Solicitar ajuste'}</button></div></form></article>);
}
function Ajustes({ d, j, ir, refrescar }: Comun & { j: Jornada }) {
  const a = j.filas.filter((f) => f.ajuste && f.ajuste.estado !== 'devuelta');
  return (<article><h2>Resolución de ajustes</h2><p>Resuelve Gerencia o el administrador. Quien solicita no aprueba.</p>
    {a.map((f) => <section className="il" key={f.id}><Rotulo f={f} />{f.ajuste!.estado === 'aprobada' ? <Fila accion={<Link className="bt" href={enlaceKardex(f, j.corte)}>Ver Kardex</Link>}>{f.ajuste!.referencia} · Aplicado</Fila> : <Resolver f={f} j={j} d={d} ir={ir} refrescar={refrescar} />}</section>)}
    {!a.length && <p>Sin solicitudes en esta jornada.</p>}<button type="button" onClick={() => ir('conciliacion')}>Volver a conciliación</button></article>);
}
function Resolver({ f, j, d, ir, refrescar }: { f: FilaJornada; j: Jornada; d: PanelInventario; ir: Comun['ir']; refrescar: () => void }) {
  const a = f.ajuste!, [ref, setRef] = useState(''), { preguntar, avisar } = useMarco(), propio = a.solicitado_por === d.yo, puede = d.aprueba && !propio;
  const resolver = (si: boolean) => { if (ref.trim().length < 3) return avisar('Registre una referencia de decisión.'); preguntar({ titulo: si ? 'Aprobar y aplicar' : 'Devolver solicitud', boton: si ? 'Aprobar y aplicar' : 'Devolver', cuerpo: <><p>{f.codigo} · {f.lugar} · {signoKg(Number(a.kg))}</p><p>{si ? 'La diferencia se aplica una sola vez y queda en el Kardex.' : 'Se devuelve sin mover existencias.'}</p></>,
    alAceptar: async () => { const r = await llamar('alm_ajuste_resolver', { p_id: a.id, p_aprobar: si, p_referencia: ref.trim() }); if (!r.ok) return r.mensaje; refrescar(); ir('ajustes', si ? 'Ajuste aplicado una vez. Consulte el Kardex.' : 'Devuelto sin mover existencias.'); } }); };
  return (<><p>{j.codigo} · {a.causa} · {a.respaldo} · Solicitó {a.pidio}</p><div className="hint">Cambio solicitado {signoKg(Number(a.kg))} · Saldo previsto {kg(Number(f.kg ?? 0))}</div>
    {puede ? <><div className="grid"><label>Resuelve<input readOnly value={d.nombre ?? 'Su usuario'} /></label><label>Referencia de decisión<input value={ref} maxLength={80} onChange={(e) => setRef(e.target.value)} /></label></div><div className="row endL"><button type="button" onClick={() => resolver(false)}>Devolver</button><button type="button" className="main" onClick={() => resolver(true)}>Aprobar y aplicar</button></div></>
      : <p>{propio ? 'Usted la solicitó: la resuelve otra persona.' : 'Espera la decisión de Gerencia o del administrador.'}</p>}</>);
}

// ─── Historial ────────────────────────────────────────────────────────────────────────────────────────────────────
function Historial({ d, leyendo }: Comun) {
  return <article><h2>Actas de inventario</h2>{d.jornadas.map((x, i) => <Acta key={`${x.id}${x.estado}`} x={x} abierta={i === 0} />)}{!d.jornadas.length && <p>{leyendo ? 'Actualizando…' : 'No hay jornadas registradas.'}</p>}</article>;
}
function Acta({ x, abierta }: { x: JornadaResumen; abierta: boolean }) {
  const [abre, setAbre] = useState(abierta), [j, setJ] = useState<Jornada | null>(null), [mal, setMal] = useState('');
  useEffect(() => { if (!abre || j) return; let vale = true; void llamar<Jornada | null>('alm_jornada_ver', { p_id: x.id }).then((r) => { if (vale) { if (r.ok) setJ(r.datos); else setMal(r.mensaje); } }).catch(() => vale && setMal('No hay conexión. Cierre y vuelva a abrir el acta.')); return () => { vale = false; }; }, [abre, j, x.id]);
  return (<details className="helpL" open={abre}><summary onClick={(e) => { e.preventDefault(); setAbre(!abre); }}>{x.codigo} · {fechaHoraBo(x.corte)} · {ESTADO_JORNADA[x.estado]}</summary><p>{TIPO_JORNADA[x.tipo]} · {x.filas} referencias</p>{mal && <p role="alert">{mal}</p>}
    {!j ? !mal && <p>Leyendo el acta…</p> : <><details className="helpL"><summary>Bitácora y responsables</summary>{j.bitacora.map((b, i) => <p key={i}>{fechaHoraBo(b.en)} · {b.por ? `${b.por} · ` : ''}{b.texto}</p>)}</details>
      {j.estado === 'en_conteo' ? 'Conteo en curso.' : <>{j.filas.map((f) => <Fila key={f.id} accion={!f.contado ? 'Sin lectura' : j.ve_libros ? kg(Number(f.kg ?? 0)) : 'Contado'}>{f.codigo}{f.estado ? ` · ${f.estado}` : ''}</Fila>)}
        {j.ve_libros && <div className="row endL"><a className="bt" href={`/almacen/inventario/acta?id=${j.id}&formato=excel`}>Excel</a><a className="bt" target="_blank" rel="noreferrer" href={`/almacen/inventario/acta?id=${j.id}`}>Acta / PDF</a></div>}</>}</>}</details>);
}
