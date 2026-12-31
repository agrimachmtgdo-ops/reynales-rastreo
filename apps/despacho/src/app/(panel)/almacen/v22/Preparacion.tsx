'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useRef, useState, useTransition } from 'react';
import { kg } from '@/lib/almacenes';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { llano } from '@/lib/almacenesV22';
import { llamar } from './accion';
import { Titulo, nuevoUid, useMarco } from './Marco';
import { Dato, Momento, aIso, ahoraBo } from './piezas';
import FichaCarga from './FichaCarga';
import type { Carga, Cargas, Cuadrilla, DocumentoCarga, Ficha } from './tiposCarga';

export type Vista = 'exportacion' | 'local' | 'historial' | 'porteria';
export interface Existencia { grupo: string; lote_id: string; presentacion: string; kg: number; libres: number; libreKg: number }
interface Props { inicial: Vista; abrir: string; error: string | null; exportacion: DocumentoCarga[] | null; local: DocumentoCarga[] | null; historial: Cargas | null; existencias: Existencia[] | null; base: Record<string, string>; cuadrillas: Cuadrilla[]; carga: boolean; porteriaLocal: boolean }

const RUTA: Record<Vista, string> = { exportacion: '/almacen', local: '/almacen?ver=local', historial: '/almacen?ver=historial', porteria: '/almacen?ver=porteria' };
const MODO: Record<string, string> = { cuadrilla: 'Cuadrilla externa', planta: 'Personal propio', comprador: 'Comprador', mecanizada: 'Mecanizada' };
export const pesoDe = (d: { lineas: { cantidad: number; kg_unidad: number }[] }) => d.lineas.reduce((t, l) => t + Number(l.cantidad) * Number(l.kg_unidad), 0);
/** «20 sacos», «1.200 kg» o «10 sacos + 2 big bags»: nunca suma unidades distintas. */
export function cuantos(lineas: { cantidad: number; presentacion: string }[]) {
  const u = { sacos: 0, bolsones: 0, granel: 0 };
  for (const l of lineas) u[l.presentacion === 'granel' ? 'granel' : l.presentacion.startsWith('big') ? 'bolsones' : 'sacos'] += Number(l.cantidad);
  return [u.sacos && `${u.sacos.toLocaleString('es-BO')} ${u.sacos === 1 ? 'saco' : 'sacos'}`, u.bolsones && `${u.bolsones.toLocaleString('es-BO')} ${u.bolsones === 1 ? 'big bag' : 'big bags'}`, u.granel && `${kg(u.granel)} a granel`].filter(Boolean).join(' + ') || '0 sacos';
}
export const nombres = (lineas: { producto: string }[]) => [...new Set(lineas.map((l) => l.producto))].join(', ');

export default function Preparacion(x: Props) {
  const [vista, setVista] = useState<Vista>(x.inicial), [ficha, setFicha] = useState<Ficha | DocumentoCarga | null>(null), [doc, setDoc] = useState(x.abrir), [va, setVa] = useState(false), { avisar } = useMarco(), router = useRouter(), [leyendo, leer] = useTransition(), refrescar = () => leer(() => router.refresh());
  const patio = x.historial?.cargas.filter((c) => c.estado === 'En patio') ?? [], uids = useRef<Record<string, string>>({});
  const ir = useCallback((v: Vista, documento = '', mensaje = '') => {
    setVista(v); setFicha(null); setDoc(documento); avisar(mensaje); window.scrollTo(0, 0);
    try { history.replaceState(null, '', documento && v === 'historial' ? `${RUTA[v]}&doc=${encodeURIComponent(documento)}` : RUTA[v]); sessionStorage.removeItem('v22:ficha'); } catch { /* comodidad */ }
  }, [avisar]);
  const abrir = useCallback(async (d: DocumentoCarga, silencio = false) => {
    if (d.bloqueo) { setFicha(d); return; }
    if (!silencio) setVa(true);
    try {
      const uid = (uids.current[d.id] ??= nuevoUid()), a = d.prep ? { ok: true as const, datos: d.prep } : await llamar<string>('alm_preparar', { p_canal: d.canal, p_documento: d.id, p_uid: uid });
      if (!a.ok) return avisar(a.mensaje);
      const f = await llamar<Ficha | null>('alm_preparacion_ver', { p_id: a.datos });
      if (!f.ok || !f.datos) return avisar(f.ok ? 'Esa preparación ya no existe: actualice la lista.' : f.mensaje);
      avisar(''); setFicha(f.datos); window.scrollTo(0, 0);
      try { sessionStorage.setItem('v22:ficha', `${d.canal}:${d.id}`); } catch { /* comodidad */ }
    } catch { avisar('No hay conexión. Revise la señal y vuelva a pulsar.'); } finally { setVa(false); }
  }, [avisar]);
  // Al volver de otro submódulo sigue abierta la carga que se estaba preparando.
  const retoma = useRef(false);
  useEffect(() => {
    if (retoma.current) return; retoma.current = true;
    try { const [c, id] = (sessionStorage.getItem('v22:ficha') ?? '').split(':'); if (c === x.inicial) { const d = (c === 'local' ? x.local : x.exportacion)?.find((y) => y.id === id && y.prep); if (d) void abrir(d, true); } } catch { /* comodidad */ }
  }, [x, abrir]);

  const lista = vista === 'local' ? x.local : x.exportacion;
  return (<>
    <Titulo texto={vista === 'porteria' ? 'Portería' : 'Preparación y carga'} />
    <div id="v22-panel">
      {vista === 'porteria' ? <div className="row sub"><button type="button" onClick={() => ir(x.exportacion ? 'exportacion' : 'local')}>← Preparación y carga</button></div>
        : <div className="row sub loadNav" role="group" aria-label="Preparación y carga">
          {([['exportacion', 'Exportaciones', !!x.exportacion], ['local', 'Ventas locales', !!x.local], ['historial', 'Historial', true]] as const).map(([v, t, si]) => si && <button type="button" key={v} aria-pressed={v === vista} className={v === vista ? 'active' : ''} onClick={() => { ir(v); refrescar(); }}>{t}</button>)}
          <button type="button" className="gateLink" onClick={() => { ir('porteria'); refrescar(); }}>Portería · {patio.length}</button></div>}
      <div id="v22-carga">
        {x.error && <div className="fallo" role="alert">{x.error}</div>}
        {vista === 'porteria' ? <Porteria patio={patio} x={x} ir={ir} refrescar={refrescar} leyendo={leyendo} /> : vista === 'historial' ? <Historial x={x} doc={doc} ir={ir} refrescar={refrescar} leyendo={leyendo} />
          : ficha ? <FichaCarga key={ficha.id} inicial={ficha} x={x} salir={(m) => { ir(ficha.canal, '', m); refrescar(); }} cerrada={(ref) => { ir('historial', ref, `Carga cerrada · ${ref} · Pendiente de Portería.`); refrescar(); }} />
            : <Lista filas={lista ?? []} local={vista === 'local'} x={x} patio={patio} abrir={abrir} va={va} />}
      </div>
    </div>
  </>);
}
type Ir = (v: Vista, documento?: string, mensaje?: string) => void;

function Lista({ filas, local, x, patio, abrir, va }: { filas: DocumentoCarga[]; local: boolean; x: Props; patio: Carga[]; abrir: (d: DocumentoCarga) => void; va: boolean }) {
  // La barra resume lo que más piden estos documentos; el detalle por lote está dentro de cada carga.
  const veces = new Map<string, number>(); for (const l of filas.flatMap((d) => d.lineas)) { const k = `${l.producto_id}|${l.presentacion}`; veces.set(k, (veces.get(k) ?? 0) + 1); }
  const [clave] = [...veces].sort((a, b) => b[1] - a[1])[0] ?? [''], linea = filas.flatMap((d) => d.lineas).find((l) => `${l.producto_id}|${l.presentacion}` === clave);
  const hay = linea && x.existencias?.filter((e) => e.presentacion === linea.presentacion && e.grupo === (x.base[linea.producto_id] ?? linea.producto_id)), un = linea ? (linea.presentacion.startsWith('big') ? 'big bags' : 'sacos') : '';
  return (<>
    <article className="tasksL">
      {hay && linea && <div className="av22"><b>{linea.producto.split(' ')[0]} · {linea.presentacion === 'granel' ? `${kg(hay.reduce((t, e) => t + e.libreKg, 0))} disponibles a granel` : `${hay.reduce((t, e) => t + e.libres, 0).toLocaleString('es-BO')} ${un} disponibles de ${kg(linea.kg_unidad)}`}</b>Excluye apartados, parciales y restricciones</div>}
      <div className="row"><h2>{local ? 'Retiros en planta' : 'Camiones por preparar'}</h2><small>Habilitados · {filas.filter((d) => !d.bloqueo).length}</small></div>
      {filas.map((d) => (<div className="orderL" key={d.id}>
        <div><b>{d.ref} · {d.cliente}</b><small>{d.placa ? `${d.placa} · ` : ''}{nombres(d.lineas)}</small></div>
        <div><b>{cuantos(d.lineas)}</b><small>{kg(pesoDe(d))}</small></div>
        <div><span className={d.bloqueo ? 'note' : 'tag'}>{d.bloqueo ? 'Bloqueado' : d.paso || d.empezada ? 'En preparación' : 'Habilitado'}</span></div>
        {d.empezada && !d.prep && !d.bloqueo ? <Link className="bt main" href={`/almacen/${d.id}`}>Continuar</Link>
          : <button type="button" className={d.bloqueo ? '' : 'main'} disabled={va || (!d.bloqueo && !x.carga && !d.prep)} onClick={() => abrir(d)}>{d.bloqueo ? 'Ver motivo' : d.paso ? 'Continuar' : 'Preparar'}</button>}
      </div>))}
      {!filas.length && <p>Sin documentos pendientes.</p>}
    </article>
    {patio.length > 0 && <div className="hint">Pendientes de Portería · {patio.map((c) => c.ref).join(' · ')}</div>}
  </>);
}

const txt = (v: unknown) => (typeof v === 'string' || typeof v === 'number' ? String(v) : '');
const cuando = (v: unknown) => (typeof v === 'string' && v ? fechaHoraBo(v) : '—');
function Historial({ x, doc, ir, refrescar, leyendo }: { x: Props; doc: string; ir: Ir; refrescar: () => void; leyendo: boolean }) {
  const [q, setQ] = useState(''), [est, setEst] = useState(''), [dia, setDia] = useState(''), { preguntar } = useMarco(), h = x.historial;
  if (!h) return null;
  const vistas = h.cargas.filter((c) => (!est || c.estado === est) && (!dia || new Date(Date.parse(c.cerrado_en) - 4 * 3_600_000).toISOString().startsWith(dia))
    && llano([c.ref, c.pedido, c.canal === 'local' ? 'venta local nota' : 'exportacion', c.cliente, c.placa, c.lotes?.map((l) => l.codigo).join(' ')].join(' ')).includes(llano(q.trim())));
  const descargar = (c: Carga) => preguntar({ titulo: `Descarga total · ${c.ref}`, boton: 'Registrar descarga', cuerpo: <><div className="hint warn">Se devolverán {kg((c.lotes ?? []).reduce((t, l) => t + Number(l.kg), 0))} a los lotes originales. La carga y su reversión permanecerán vinculadas.</div>
    <div className="grid"><label>Autorización de Gerencia<input name="ref" required minLength={3} maxLength={80} placeholder="Referencia" /></label><label>Motivo<input name="motivo" required minLength={5} maxLength={200} /></label></div></>,
    alAceptar: async (f) => { const r = await llamar('alm_descargar', { p_id: c.prep, p_referencia: txt(f.get('ref')).trim(), p_motivo: txt(f.get('motivo')).trim() }); if (!r.ok) return r.mensaje; refrescar(); ir('historial', c.ref, 'Retorno registrado. La carga original permanece en el historial.'); } });
  return (<>
    <article>
      <div className="grid"><label>Buscar carga<input type="search" placeholder="Placa, pedido, nota, cliente o lote" value={q} onChange={(e) => setQ(e.target.value)} /></label>
        <label>Estado<select value={est} onChange={(e) => setEst(e.target.value)}><option value="">Todos</option>{['En patio', 'Salió', 'Descargada'].map((o) => <option key={o}>{o}</option>)}</select></label>
        <label>Fecha de cierre · Bolivia<input type="date" value={dia} onChange={(e) => setDia(e.target.value)} /></label></div><hr />
      <div>
        {vistas.map((c) => { const d = c.datos ?? {}, e = c.estibaje, ext = e?.participaciones.filter((p) => p.modalidad === 'cuadrilla').reduce((t, p) => t + Number(p.cantidad), 0) ?? 0, prod = c.lineas[0]?.producto_id, fuera = c.estado === 'Descargada', nominal = (c.lotes ?? []).reduce((t, l) => t + Number(l.kg), 0); return (
          <details className="recordL" key={`${c.prep ?? c.documento_id}${c.ref}`} open={c.ref === doc || undefined}>
            <summary className="orderL"><div><b>{c.ref} · {c.cliente}</b><small>{c.placa ?? 'A pie'} · {fechaHoraBo(c.cerrado_en)}</small></div><b>{cuantos(c.lotes ?? c.lineas)}</b><span className={c.estado === 'Salió' ? 'tag' : 'note'}>{c.estado} ⌄</span></summary>
            <div className="wrapL"><p>{[c.conductor, nombres(c.lineas), `${kg(nominal)} nominales`].filter(Boolean).join(' · ')}</p>
              {(c.lotes ?? []).map((l, i) => <Dato key={i} n={`${l.codigo}${l.lugar ? ` · ${l.lugar}` : ''}`}>{cuantos([l])}</Dato>)}
              {c.canal === 'local' ? (d.retiro ? <p>Retiro · {d.retiro === 'pie' ? 'A pie' : 'Vehículo'}</p> : null) : <>
                {c.ticket && <Dato n={`Ticket ${c.ticket} · Neto de balanza`}>{c.neto == null ? 'Sin dato' : kg(c.neto)}</Dato>}
                {c.peso?.diferencia != null && <Dato n={`Diferencia · Margen vigente ${kg(c.peso.margen)}`}>{kg(c.peso.diferencia)}</Dato>}
                {c.peso?.autorizacion && <div className="hint warn">{c.peso.autorizacion}</div>}
                {(c.precintos || c.muestra) && <p>{[c.precintos && `Precintos ${c.precintos}`, c.muestra && `Muestra ${c.muestra}`].filter(Boolean).join(' · ')}</p>}
                {(txt(d.observacion) || Number(d.rotos) > 0) && <small>{[txt(d.observacion), Number(d.rotos) > 0 ? `Reposiciones ${txt(d.rotos)} · ${txt(d.reposicion)}` : ''].filter(Boolean).join(' · ')}</small>}</>}
              {e && <><h3>Estibaje · {c.ref}</h3>{e.participaciones.map((p, i) => <Dato key={i} n={`${MODO[p.modalidad] ?? p.modalidad} · ${p.nombre}`}>{Number(p.cantidad).toLocaleString('es-BO')} {(c.lotes ?? []).every((l) => l.presentacion === 'granel') ? (c.canal === 'local' ? 'kg' : 't') : 'sacos'}</Dato>)}
                <div className="hint">{fuera ? 'Parte suspendido por descarga · Revisar el trabajo antes de liquidar.' : !ext ? 'Sin cobro automático de cuadrilla externa.' : [`${ext.toLocaleString('es-BO')} sacos externos`, c.externo && (c.externo.sin_tarifa || c.externo.importe == null ? 'Tarifa por definir' : `Bs ${Number(c.externo.importe).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`), c.liquidacion].filter(Boolean).join(' · ')}</div>
                {(e.extra || e.nota) && <p>{[e.extra && `Extra por revisar · ${e.extra}`, e.nota].filter(Boolean).join(' · ')}</p>}</>}
              <details className="helpL"><summary>Horas y trazabilidad</summary>{c.prep ? <p>Llegada {cuando(d.llegada)} · Inicio {cuando(d.inicio)} · Fin {cuando(d.fin)}</p> : <p>Carga registrada antes de este módulo.</p>}{c.salida_en && <p>Salida física {fechaHoraBo(c.salida_en)}</p>}{c.bitacora.map((b, i) => <p key={i}>{fechaHoraBo(b.en)} · {b.por ? `${b.por} · ` : ''}{b.texto}</p>)}</details>
              <div className="row endL">{prod && <Link className="bt" href={`/lotes/movimientos?producto=${x.base[prod] ?? prod}&documento=${encodeURIComponent(c.ref)}&desde=${fechaBo(c.cerrado_en).split('/').reverse().join('-')}&de=carga`}>Ver Kardex</Link>}
                {c.estado === 'En patio' && <button type="button" className="main" onClick={() => ir('porteria')}>Ir a Portería</button>}
                {c.estado === 'En patio' && h.descarga && c.prep && <button type="button" onClick={() => descargar(c)}>Descarga autorizada</button>}</div>
            </div>
          </details>); })}
        {!vistas.length && <p>{leyendo ? 'Actualizando…' : 'No hay cargas cerradas para esta consulta.'}</p>}
      </div>
    </article>
    {h.liberadas.length > 0 && <details className="helpL"><summary>Preparaciones liberadas · {h.liberadas.length}</summary>{h.liberadas.map((l, i) => <p key={i}>{fechaHoraBo(l.en)} · {[l.por, l.ref, l.resolucion?.lotes?.map((q) => `${q.codigo} × ${q.cantidad}`).join(', '), l.resolucion?.motivo, l.resolucion?.responsable && `Retorno a cargo de ${l.resolucion.responsable}`].filter(Boolean).join(' · ')}</p>)}</details>}
  </>);
}

function HoraSalida({ min }: { min: string }) {
  const [v, setV] = useState(ahoraBo);
  return <><Momento texto="Hora real de salida · Bolivia" valor={v} poner={setV} min={min} /><input type="hidden" name="hora" value={v} /></>;
}
function Porteria({ patio, x, ir, refrescar, leyendo }: { patio: Carga[]; x: Props; ir: Ir; refrescar: () => void; leyendo: boolean }) {
  const { preguntar } = useMarco();
  const verificar = (c: Carga) => preguntar({ titulo: `Portería · ${c.ref}`, boton: 'Confirmar salida', cuerpo: <><p>{[c.placa ?? 'Retiro a pie', c.conductor].filter(Boolean).join(' · ')}</p><Dato n="Carga cerrada">{fechaHoraBo(c.cerrado_en)}</Dato>
    {c.canal === 'local' ? (txt(c.datos?.identificacion) && <p>Referencia de retiro · {txt(c.datos?.identificacion)}</p>) : c.precintos && <p>Precintos · {c.precintos}</p>}
    <label className="mvCheck"><input type="checkbox" name="identidad" />Identidad y carga verificadas</label><label className="mvCheck"><input type="checkbox" name="autorizacion" />Autorización de salida verificada</label>
    <HoraSalida min={new Date(Date.parse(c.cerrado_en) - 4 * 3_600_000).toISOString().slice(0, 16)} /><div className="hint">Se cierra el saldo en patio. No hay otro egreso de la nave.</div></>,
    alAceptar: async (f) => {
      const h = txt(f.get('hora'));
      if (!f.get('identidad') || !f.get('autorizacion') || !h) return 'Salida pendiente. Revise identidad, autorización y hora física.';
      const r = await llamar('alm_salida_fisica', { p_canal: c.canal, p_documento: c.documento_id, p_identidad: true, p_autorizacion: true, p_hora: aIso(h) });
      if (!r.ok) return r.mensaje;
      refrescar(); ir('historial', c.ref, 'Salida física confirmada · Sin nuevo descuento de la nave.');
    } });
  return (<><article><h2>Salidas pendientes · {patio.length}</h2><p>Confirme la identidad y la salida física. El GPS solo aporta evidencia complementaria.</p>
    {patio.map((c) => <div className="orderL" key={c.documento_id}><div><b>{c.placa ?? 'Retiro a pie'} · {c.ref}</b><small>{[c.conductor, c.cliente].filter(Boolean).join(' · ')}</small></div><b>{cuantos(c.lotes ?? c.lineas)}</b><span className="tag">Carga cerrada</span>
      <button type="button" className="main" disabled={c.canal === 'local' && !x.porteriaLocal} onClick={() => verificar(c)}>Verificar</button></div>)}
    {!patio.length && <div className="hint">{leyendo ? 'Actualizando…' : 'Sin salidas pendientes.'}</div>}</article>
    <div className="row"><button type="button" onClick={() => ir('historial')}>Ver historial de cargas</button></div></>);
}
