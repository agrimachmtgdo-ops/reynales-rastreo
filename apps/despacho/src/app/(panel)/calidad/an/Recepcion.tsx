'use client';
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { aIso, coincide, errorToma, momento, numero } from '@/lib/analisis';
import type { DatosRecepcion, Entrada } from '@/lib/analisisRecepcion';
import type { FichaRubros } from '@/lib/calidadOperativaServidor';
import { avisoHumedad, ayudaRubro, castigoRubro, errorRubro, esRubroFijo, gradoMuestra, problemasMuestra, problemasRubros, RUBROS, sobreTope, type Valores } from '@/lib/recepciones';
import { mensajeFallo } from '@/lib/subir';
import { useBorrador } from '../borrador';
import Marco, { Titulo, useGuardar, useMarco } from './Marco';
import { Archivos, CampoToma, Etiqueta, subirACalidad, useIr, type Toma } from './piezas';

type Tab = 'materias' | 'ingredientes' | 'historial' | 'guia';
const TITULO: Record<Tab, [string, string]> = {
  materias: ['Recepción de materias primas', 'Seleccione una entrada pendiente de Báscula.'], ingredientes: ['Recepción de ingredientes', 'Revise el respaldo de cada lote antes de decidir su uso.'],
  historial: ['Historial de recepción', 'Decisiones registradas en Báscula y Calidad.'], guia: ['Guía de recepción', 'Análisis · Planta Yacuiba'],
};
const de = (e: Entrada): Tab => (e.hecha ? 'historial' : e.ingrediente ? 'ingredientes' : 'materias');
interface Props extends DatosRecepcion { vista: string; puede: boolean; tolerancia: number; usuario: string; funcion: string }

export default function Recepcion(p: Props) {
  const ir = useIr('/calidad/recepcion');
  const abierta = p.entradas.find((e) => e.id === p.elegida) ?? null;
  const tab: Tab = abierta ? de(abierta) : (['materias', 'ingredientes', 'historial', 'guia'] as Tab[]).find((x) => x === p.vista) ?? 'materias';
  const lista = (t: Tab) => p.entradas.filter((e) => de(e) === t).sort((a, b) => (t === 'historial' ? b.entrada.localeCompare(a.entrada) : Number(!!a.nota) - Number(!!b.nota) || a.entrada.localeCompare(b.entrada)));
  const nombre = (t: Tab, x: string) => <>{x}<span>{lista(t).length}</span></>;
  return <Marco vista={1} valor={tab} poner={(t) => ir(t === 'materias' ? {} : { vista: t })} pestanas={[{ id: 'materias', nombre: nombre('materias', 'Materias primas') }, { id: 'ingredientes', nombre: nombre('ingredientes', 'Ingredientes') }, { id: 'historial', nombre: nombre('historial', 'Historial') }, { id: 'guia', nombre: 'Guía' }]}>
    <Titulo texto={TITULO[tab][0]} bajada={TITULO[tab][1]} />
    {tab === 'guia' ? <Guia ir={() => ir({})} /> : <Lista key={tab} {...p} tab={tab} lista={lista(tab)} abierta={abierta} ir={(id) => ir({ r: id })} />}
  </Marco>;
}

function Lista({ tab, lista, abierta, ir, ...p }: Props & { tab: Tab; lista: Entrada[]; abierta: Entrada | null; ir: (id: string) => void }) {
  const [q, setQ] = useState(''); const [borradores, setBorradores] = useState<Set<string>>(new Set());
  const v = lista.filter((e) => coincide(q, e.producto, e.lote, e.ticket, e.placa, e.proveedor));
  const r = abierta && v.some((e) => e.id === abierta.id) ? abierta : v[0] ?? null;
  // La ficha de medición llega del servidor para la entrada elegida.
  const falta = !!r && tab === 'materias' && r.id !== abierta?.id && r.id !== lista[0]?.id;
  useEffect(() => { if (falta && r) ir(r.id); }, [falta, r, ir]);
  const revisar = () => { try { setBorradores(new Set(lista.filter((e) => localStorage.getItem(`calidad:${p.usuario}:an-recepcion:${e.id}`)).map((e) => e.id))); } catch { /* sin almacenamiento */ } };
  // eslint-disable-next-line react-hooks/set-state-in-effect, react-hooks/exhaustive-deps -- los borradores viven en el equipo
  useEffect(revisar, [lista.length, r?.id]);
  return <section>
    <aside aria-label="Entradas"><article><input type="search" aria-label="Buscar recepción" placeholder="Producto, lote, placa o ticket" value={q} onChange={(e) => setQ(e.target.value)} />
      <div className="cards">{v.length === 0 ? <p className="hint">{q ? 'Sin coincidencias.' : 'Sin pendientes.'}</p> : v.map((e) => <button type="button" key={e.id} className="ticket" aria-current={e.id === r?.id} onClick={() => ir(e.id)}>
        <div className="row">{e.ticket}<Etiqueta t={e.estado} /></div>{e.producto}<small>{[e.lote ?? 'Sin lote todavía', e.placa].join(' · ')}</small><small>{e.peso}{borradores.has(e.id) ? ' · Borrador' : ''}</small></button>)}</div></article></aside>
    <div id="an-panel">{r && <article>
      <div className="row"><h2 className="grow">{r.producto}{r.lote ? ` · ${r.lote}` : ''}</h2><Etiqueta t={r.estado} /></div>
      <div className="grid meta"><div><small>Proveedor</small>{r.proveedor}</div><div><small>Ticket · Placa</small>{r.ticket} · {r.placa}</div><div><small>Peso de Báscula</small>{r.peso}</div></div>
      <details><summary>Entrada y antecedentes · {momento(r.entrada)}</summary><Bitacora l={r.bitacora} />
        <div className="row" style={{ marginBottom: 10 }}><Link className="bt" href={`/produccion/recepciones/${r.id}`}>Ver en Báscula</Link>{r.loteId && <Link className="bt" href={`/lotes/${r.loteId}`}>Ver lote</Link>}</div></details>
      {r.hecha ? <><h3 style={{ marginTop: 18 }}>Decisión registrada</h3><Bitacora l={(r.bitacora.filter((x) => /^(Calidad|Báscula|Decisión)/.test(x.quien) && !/^Entrada registrada/.test(x.texto)).slice(0, 1).length ? r.bitacora.filter((x) => /^(Calidad|Báscula|Decisión)/.test(x.quien) && !/^Entrada registrada/.test(x.texto)) : r.bitacora).slice(0, 1)} />
        {r.ingreso?.revisar && <div className="hint warn"><b>{r.ingreso.revisar}</b>{r.ingreso.evidencias.map((t) => <div key={t}>{t}</div>)}{r.loteId && <Link href={`/lotes/${r.loteId}`}>Revisar el lote ›</Link>}</div>}<p className="hint">Solo consulta. {r.ingreso?.linea ? `Decisión: ${r.estado.toLowerCase()} · ${r.ingreso.linea}.` : r.decididaPor ? `La recepción ya fue evaluada por ${r.decididaPor}.` : 'Esta entrada ya no admite evaluación.'}</p></>
        : r.nota ? <p className="hint">{r.nota}</p>
        : !p.puede ? <p className="hint">Usted puede consultar. La evaluación la registran Producción, Almacén o el administrador.</p>
        : r.ingrediente ? <FormaIngrediente key={r.id} {...p} r={r} alBorrador={revisar} />
        : p.ficha && !falta ? <FormaMateria key={r.id} {...p} r={r} ficha={p.ficha} alBorrador={revisar} /> : <p className="hint">Cargando la ficha de medición…</p>}
    </article>}</div>
  </section>;
}
const Bitacora = ({ l }: { l: Entrada['bitacora'] }) => l.map((x, i) => <div className="line" key={i}><div><b>{x.quien}</b><small>{momento(x.en)}</small></div><div>{x.texto}</div></div>);

type Decision = '' | 'aceptado' | 'condicion' | 'retenido' | 'rechazado';
const DECISIONES: [Decision, string][] = [['aceptado', 'Aceptado'], ['condicion', 'Aceptado con condición'], ['retenido', 'Retenido'], ['rechazado', 'Rechazado']];
type Comun = { toma: Toma; decision: Decision; motivo: string };
interface FormaProps { r: Entrada; usuario: string; tolerancia: number; funcion: string; alBorrador: () => void }

/** Lo que comparten las dos evaluaciones: borrador por persona y entrada, aviso al salir, revisión y envío único. */
function useForma<T extends Comun>(p: FormaProps, inicial: T) {
  const b = useBorrador<T>(`${p.usuario}:an-recepcion:${p.r.id}`, inicial); const { ocupar, preguntar, avisar } = useMarco(); const guardar = useGuardar();
  const [guardado, setGuardado] = useState(false), [error, setError] = useState('');
  const pendiente = b.sucio && !guardado && !b.recuperado;
  useEffect(() => { ocupar(pendiente); return () => ocupar(false); }, [pendiente, ocupar]);
  const cambiar = (c: Partial<T>) => { setGuardado(false); setError(''); b.cambiar(c); };
  const borrador = () => { b.cambiar({}); setGuardado(true); p.alBorrador(); avisar('Borrador guardado en este equipo. Sin dictamen.'); };
  const revisar = (falta: string[], resumen: string, datos: () => Promise<Record<string, unknown>> | Record<string, unknown>) => {
    if (falta.length) return setError(falta.join(' '));
    preguntar({ titulo: 'Confirmar decisión', cuerpo: <>{p.r.producto}{p.r.lote ? ` · ${p.r.lote}` : ''} · {p.r.ticket}<hr />{resumen}<hr />No genera movimientos de inventario.</>, alAceptar: async () => {
      let d: Record<string, unknown>;
      try { d = await datos(); } catch (e) { return mensajeFallo(e, 'No se pudo subir el respaldo. Sus datos siguen en el formulario.'); }
      const e = await guardar('ana_recepcion_evaluar', { p_recepcion: p.r.id, p_datos: { uid: b.datos.uid, ...d } }, 'Decisión registrada en el historial.');
      if (!e) { b.limpiar(); p.alBorrador(); }
      return e;
    } });
  };
  return { d: b.datos, cambiar, borrador, revisar, error, recuperado: b.recuperado, descartar: () => { b.limpiar(); setGuardado(false); p.alBorrador(); } };
}
const Recuperado = ({ si, descartar }: { si: boolean; descartar: () => void }) => si && <div className="hint">Se recuperó su borrador de este equipo. <button type="button" onClick={descartar}>Descartar</button></div>;

function Cierre({ d, cambiar, estado, tono, bloqueo, sinPlena, error, borrador, enviar, children }: { d: Comun; cambiar: (c: Partial<Comun>) => void; estado: string; tono: boolean; bloqueo: boolean; sinPlena: boolean; error: string; borrador: () => void; enviar: () => void; children?: React.ReactNode }) {
  const exige = d.decision && d.decision !== 'aceptado';
  return <>
    <div className={`hint${tono ? ' warn' : ''}`} role="status">{estado}</div>
    <div className="grid two"><label>Decisión de Calidad *<select value={d.decision} onChange={(e) => cambiar({ decision: e.target.value as Decision })}><option value="">Seleccionar decisión</option>{DECISIONES.map(([v, t]) => <option key={v} value={v} disabled={(v === 'aceptado' && (bloqueo || sinPlena)) || (v === 'condicion' && bloqueo)}>{t}</option>)}</select></label>
      <label>{d.decision === 'condicion' ? 'Condición de aceptación' : 'Fundamento'}{exige ? ' *' : ' (opcional)'}<input maxLength={240} placeholder="Escriba el motivo" value={d.motivo} onChange={(e) => cambiar({ motivo: e.target.value })} /></label></div>
    {children}
    {error && <div id="an-why" role="alert" className="fallo">{error}</div>}
    <div className="row actions"><button type="button" onClick={borrador}>Guardar borrador</button><button type="button" className="main" onClick={enviar}>Revisar decisión →</button></div>
  </>;
}
const nombreDecision = (d: Decision) => DECISIONES.find(([v]) => v === d)?.[1] ?? '';

type DM = Comun & { med: Record<string, string>; olor: string; insectos: string; medida: string; responsable: string; seguimiento: string };
const num = (t: string | undefined) => { const s = (t ?? '').trim(); const n = Number(s.replace(',', '.')); return !s || !Number.isFinite(n) ? null : n; };

function FormaMateria({ ficha, fichaVersion, ...p }: FormaProps & { ficha: FichaRubros; fichaVersion: number | null }) {
  const inicial = useMemo<DM>(() => ({ toma: { en: '', ref: `M-${p.r.ticket}`, tardio: '' }, med: {}, olor: '', insectos: '', decision: '', motivo: '', medida: '', responsable: '', seguimiento: '' }), [p.r.ticket]);
  const { d, cambiar, borrador, revisar, error, recuperado, descartar } = useForma<DM>(p, inicial);
  const { rubros, castigos, propios } = ficha; const valor = (x: string) => num(d.med[x]);
  const valores: Valores = Object.fromEntries(RUBROS.map((x) => [x, valor(x)]));
  const g0 = castigos.length && valor('humedad') != null && valor('impurezas') != null ? gradoMuestra(castigos, valores) : null;
  const g = g0 ? { ...g0, grado: Math.max(Math.round((g0.grado - propios.reduce((s, c) => s + castigoRubro(c.tramos, valor(c.rubro)), 0)) * 100) / 100, 0) } : null;
  const problemas = [...problemasMuestra(g, d.insectos === 'si', d.olor || null), ...problemasRubros(rubros, valor, propios, g?.sobreMaximo ?? [])];
  const humedad = avisoHumedad(castigos, valor('humedad'));
  const decision: Decision = d.decision === 'aceptado' && problemas.length ? '' : d.decision;
  const vistos = rubros.map((x) => ({ x, e: (d.med[x.rubro] ?? '').trim() && valor(x.rubro) === null ? `Revise el número de ${x.nombre.toLowerCase()}.` : errorRubro(x, valor(x.rubro)) }));
  const falta = () => { const f: string[] = []; const t = errorToma(d.toma.en, d.toma.tardio, p.tolerancia, p.r.entrada); if (t) f.push(t); if (!d.toma.ref.trim()) f.push('Indique la referencia de la muestra.'); for (const v of vistos) if (v.e) f.push(v.e); if (!d.olor) f.push('Responda cómo es el olor.'); if (!d.insectos) f.push('Responda si hay insectos vivos.');
    if (!decision) f.push('Seleccione una decisión habilitada.'); if (decision && decision !== 'aceptado' && d.motivo.trim().length < 5) f.push('Escriba el fundamento o la condición.'); if (decision === 'condicion' && (d.medida.trim().length < 5 || d.responsable.trim().length < 2 || d.seguimiento.trim().length < 5)) f.push('Con condición, escriba la medida, quién responde y el seguimiento.'); return f; };
  const campo = ({ x, e }: (typeof vistos)[number]) => { const v = valor(x.rubro); const ay = ayudaRubro(castigos.find((c) => c.rubro === x.rubro), v); const tope = sobreTope(x, v); const mal = !!(d.med[x.rubro] ?? '').trim() && e;
    return <label key={x.rubro}>{x.nombre} ({x.unidad}){x.obligatorio ? ' *' : ''}<input inputMode="decimal" autoComplete="off" placeholder="Sin medir" value={d.med[x.rubro] ?? ''} aria-invalid={mal ? true : undefined} onChange={(ev) => cambiar({ med: { ...d.med, [x.rubro]: ev.target.value } })} /><output className={mal || tope || ay?.clase === 'rojo' ? 'alert' : undefined}>{mal || (tope ?? ay?.texto ?? (x.tope_alerta != null ? `Referencia ≤ ${numero(x.tope_alerta)} ${x.unidad}` : 'Sin referencia comercial'))}</output></label>; };
  const otros = vistos.filter((v) => !v.x.obligatorio); const conOtros = otros.some((v) => (d.med[v.x.rubro] ?? '') !== '');
  const estado = problemas.length ? `${problemas.join(' · ').replace(/^./, (c) => c.toUpperCase())}. Revise la condición comercial.` : humedad ?? (vistos.some((v) => v.e) || !d.olor || !d.insectos ? 'Evaluación pendiente. Complete los campos obligatorios (*).' : 'Mediciones dentro de la referencia vigente. Falta el dictamen de Calidad.');
  return <form noValidate onSubmit={(e) => e.preventDefault()}>
    <div className="row" style={{ margin: '16px 0 10px' }}><h2 className="grow">Evaluar muestra</h2><small>{p.funcion}</small></div><Recuperado si={recuperado} descartar={descartar} />
    <CampoToma v={d.toma} poner={(c) => cambiar({ toma: { ...d.toma, ...c } })} tolerancia={p.tolerancia} />
    <div className="grid two">{vistos.filter((v) => v.x.obligatorio).map(campo)}
      <label>Olor *<select value={d.olor} onChange={(e) => cambiar({ olor: e.target.value })}><option value="">Seleccionar</option><option value="normal">Normal</option><option value="moho">Moho</option><option value="otro">Otro</option></select></label>
      <label>Insectos vivos *<select value={d.insectos} onChange={(e) => cambiar({ insectos: e.target.value })}><option value="">Seleccionar</option><option value="no">No</option><option value="si">Sí</option></select></label></div>
    {otros.length > 0 && <details open={conOtros || undefined}><summary>Otros defectos medidos</summary><div className="grid">{otros.map(campo)}</div></details>}
    <small>Referencias comerciales vigentes de Compras{fichaVersion ? ` · Ficha técnica v${fichaVersion}` : ' · Sin ficha técnica aprobada'}. Los campos vacíos quedan sin medir.</small>
    <Cierre d={{ ...d, decision }} cambiar={cambiar} estado={estado} tono={problemas.length > 0 || !!humedad} bloqueo={false} sinPlena={problemas.length > 0} error={error} borrador={borrador} enviar={() => revisar(falta(), [nombreDecision(decision), d.toma.ref, `Muestra ${momento(aIso(d.toma.en) || null)}`, ...vistos.filter((v) => valor(v.x.rubro) !== null).map((v) => `${v.x.nombre} ${numero(valor(v.x.rubro))} ${v.x.unidad}`), `Olor ${d.olor}`, `Insectos vivos: ${d.insectos === 'si' ? 'sí' : 'no'}`, d.motivo.trim()].filter(Boolean).join(' · '), () => ({
      tomada_en: aIso(d.toma.en), tardio_motivo: d.toma.tardio.trim() || null, referencia: d.toma.ref.trim(), decision, motivo: d.motivo.trim() || null, olor: d.olor, insectos_vivos: String(d.insectos === 'si'), medida: d.medida, responsable: d.responsable, seguimiento: d.seguimiento,
      ...Object.fromEntries(rubros.filter((x) => esRubroFijo(x.rubro)).map((x) => [`${x.rubro}_pct`, valor(x.rubro)])), calidad: Object.fromEntries(rubros.filter((x) => !esRubroFijo(x.rubro) && valor(x.rubro) !== null).map((x) => [x.rubro, valor(x.rubro)])) }))}>
      {decision === 'condicion' && <div className="grid" style={{ marginTop: 12 }}><label>Medida *<input maxLength={300} value={d.medida} onChange={(e) => cambiar({ medida: e.target.value })} /></label><label>Responsable *<input maxLength={80} value={d.responsable} onChange={(e) => cambiar({ responsable: e.target.value })} /></label><label>Seguimiento *<input maxLength={300} value={d.seguimiento} onChange={(e) => cambiar({ seguimiento: e.target.value })} /></label></div>}
    </Cierre>
  </form>;
}

type DI = Comun & { inspeccion: string; certificado: string; doc: string };
function FormaIngrediente(p: FormaProps) {
  const inicial = useMemo<DI>(() => ({ toma: { en: '', ref: `M-${p.r.ticket}`, tardio: '' }, inspeccion: '', certificado: 'pendiente', doc: '', decision: '', motivo: '' }), [p.r.ticket]);
  const { d, cambiar, borrador, revisar, error, recuperado, descartar } = useForma<DI>(p, inicial); const [archivos, setArchivos] = useState<File[]>([]);
  const avisos = [d.certificado !== 'revisado' && `Certificado ${d.certificado}`, d.inspeccion === 'con_observaciones' && 'Inspección observada', p.r.retencion && 'Retención vigente'].filter((x): x is string => !!x);
  const bloqueo = avisos.length > 0; const decision: Decision = bloqueo && (d.decision === 'aceptado' || d.decision === 'condicion') ? '' : d.decision;
  const falta = () => { const f: string[] = []; const t = errorToma(d.toma.en, d.toma.tardio, p.tolerancia, p.r.entrada); if (t) f.push(t); if (!d.toma.ref.trim()) f.push('Indique la referencia de la muestra.'); if (!d.inspeccion) f.push('Complete la inspección física.'); if (d.certificado !== 'pendiente' && (!d.doc.trim() || !archivos.length)) f.push('Identifique el certificado del proveedor y su respaldo.');
    if (!decision) f.push('Seleccione una decisión habilitada.'); if (decision && decision !== 'aceptado' && d.motivo.trim().length < 5) f.push('Escriba el fundamento o la condición.'); return f; };
  return <>
    {p.r.retencion && <div className="hint warn">Retención desde {momento(p.r.retencion.en)} · {p.r.retencion.quien}. {p.r.retencion.motivo} Un certificado por sí solo no levanta la retención{p.r.loteId && <>: la resuelve quien la autoriza en la <Link href={`/lotes/${p.r.loteId}`}>ficha del lote</Link></>}.</div>}
    <form noValidate onSubmit={(e) => e.preventDefault()}>
      <div className="row" style={{ margin: '16px 0 10px' }}><h2 className="grow">Revisión del lote</h2><small>{p.funcion}</small></div><Recuperado si={recuperado} descartar={descartar} />
      <CampoToma v={d.toma} poner={(c) => cambiar({ toma: { ...d.toma, ...c } })} tolerancia={p.tolerancia} />
      <div className="grid two"><label>Inspección física *<select value={d.inspeccion} onChange={(e) => cambiar({ inspeccion: e.target.value })}><option value="">Seleccionar</option><option value="sin_observaciones">Sin observaciones</option><option value="con_observaciones">Con observaciones</option></select></label>
        <label>Certificado del proveedor *<select value={d.certificado} onChange={(e) => cambiar({ certificado: e.target.value })}><option value="pendiente">Pendiente</option><option value="revisado">Revisado</option><option value="observado">Observado</option></select></label></div>
      {d.certificado !== 'pendiente' && <div className="grid two" style={{ marginTop: 12 }}><label>Número del certificado del proveedor *<input maxLength={40} value={d.doc} onChange={(e) => cambiar({ doc: e.target.value })} /></label><Archivos texto="Respaldo *" valor={archivos} poner={(f) => { setArchivos(f); cambiar({}); }} /></div>}
      <small>El certificado del proveedor no es un informe de laboratorio y debe corresponder a este lote.</small>
      <Cierre d={{ ...d, decision }} cambiar={cambiar} estado={bloqueo ? `${avisos.join(' · ')}. Aceptación bloqueada.` : falta().length > 1 ? 'Evaluación pendiente. Complete los campos obligatorios (*).' : 'Respaldo identificado. Falta el dictamen de Calidad.'} tono={bloqueo} bloqueo={bloqueo} sinPlena={false} error={error} borrador={borrador}
        enviar={() => revisar(falta(), [nombreDecision(decision), d.toma.ref, `Muestra ${momento(aIso(d.toma.en) || null)}`, `Inspección ${d.inspeccion === 'sin_observaciones' ? 'sin observaciones' : 'con observaciones'}`, `Certificado ${d.certificado}${d.certificado === 'pendiente' ? '' : ` · ${d.doc.trim()}`}`, d.motivo.trim()].filter(Boolean).join(' · '), async () => ({
          tomada_en: aIso(d.toma.en), tardio_motivo: d.toma.tardio.trim() || null, referencia: d.toma.ref.trim(), decision, motivo: d.motivo.trim() || null, inspeccion: d.inspeccion, certificado: d.certificado, certificado_numero: d.certificado === 'pendiente' ? null : d.doc.trim(),
          archivos: d.certificado === 'pendiente' ? [] : await subirACalidad(p.r.loteId!, 'certificado-proveedor', archivos, () => {}) }))} />
    </form></>;
}

const Guia = ({ ir }: { ir: () => void }) => <div id="an-guide"><article>
  <span className="step">01 · BÁSCULA Y CALIDAD</span><h2>Una recepción, una evaluación</h2><p>Báscula identifica el ingreso. Calidad recupera ticket, proveedor, placa y peso. Una entrada ya evaluada queda en Historial.</p><hr />
  <span className="step">02 · MATERIAS PRIMAS</span><h2>Registrar lo medido</h2><p>Anote la hora real y solo lo que midió. Un valor sobre su máximo impide aceptar sin condición. Los límites comerciales los define Compras y los de aceptación, la ficha técnica aprobada.</p><hr />
  <span className="step">03 · INGREDIENTES</span><h2>Comprobar el origen del respaldo</h2><p>Revise la inspección física y el certificado del proveedor de ese lote. Sin certificado revisado no se acepta. Una retención sigue vigente aunque llegue el certificado.</p><hr />
  <span className="step">04 · DICTAMEN</span><h2>Revisar antes de confirmar</h2><p>La decisión condicionada, la retención y el rechazo exigen fundamento. Se guardan el usuario, la hora de la muestra y la del registro. La resolución de retenciones es un trámite autorizado aparte. Esta pantalla no cambia pesos, ubicaciones ni saldos.</p>
  <button type="button" className="main" onClick={ir}>Evaluar una recepción</button></article></div>;
