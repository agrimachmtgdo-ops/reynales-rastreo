'use client';
import Link from 'next/link';
import { useEffect, useState, type FormEvent, type ReactNode } from 'react';
import { tresDelCertificado, loQueFalta, aLocal, coincide, conclusion, dia, estadoMuestra, fueraDe, kilos, leer, limite, momento, valorTexto, type LimiteMuestra, type MuestraLab } from '@/lib/analisis';
import type { Certificado, DatosLaboratorio, Informe, LoteLab, Respaldo, Resultado } from '@/lib/analisisLaboratorio';
import type { FichaLote } from '@/lib/analisisTerminado';
import type { FilaEvaluacion } from '@/lib/calidadOperativa';
import { valoresParaCampos } from '@/lib/calidadOperativa';
import { mensajeFallo } from '@/lib/subir';
import { llamar } from './accion';
import Marco, { Dialogo, Titulo, useGuardar, useMarca, useMarco } from './Marco';
import FormaMuestraLote from './MuestraLote';
import { Archivos, Etiqueta, Pie, Respaldos, subirRespaldo, useIr, useUid } from './piezas';

type Tab = 'muestras' | 'informes' | 'certificados';
const NOMBRE: Record<Tab, string> = { muestras: 'Muestras', informes: 'Informes', certificados: 'Certificados' };
const BAJADA: Record<Tab, string> = { muestras: 'Controle envíos, plazos y resultados por muestra.', informes: 'Revise los resultados y su respaldo antes del dictamen.', certificados: 'Emita certificados de lotes liberados y consulte sus versiones.' };
interface Props extends DatosLaboratorio { vista: string; lote: string | null; muestra: string | null; informe: string | null; certificado: string | null; puede: boolean; autoriza: boolean; tolerancia: number }
type Abre = { t: 'tomar'; lote: string } | { t: 'muestra' | 'contra'; m: string } | { t: 'informe'; i: string; m: string | null } | { t: 'corregir'; i: string } | { t: 'borrador'; lote: string } | { t: 'cert' | 'anular'; c: string } | null;
interface Item { k: string; lote: string; st: string; d: string; titulo: string; sub: string; info: string; detalle: string; extra?: string; accion: string; main?: boolean; abre: Abre; kg: number | null }

const actual = (m: MuestraLab, l: Informe[]) => l.find((i) => !i.sustituido && i.resultados.some((r) => r.muestra_id === m.id)) ?? null;
const conclu = (r: Resultado) => conclusion(r.limites, r.valores);
const estadoCert = (c: Certificado) => (c.anulado_en ? 'Anulado' : c.sustituida_en ? 'Sustituido' : c.historico ? 'Histórico' : 'Vigente');

function items(p: Props, tab: Tab): Item[] {
  const kg = (id: string) => p.lotes[id]?.kg ?? null; const mu = new Map(p.muestras.map((m) => [m.id, m]));
  if (tab === 'muestras') return [
    ...p.porTomar.map((id): Item => ({ k: `t${id}`, lote: id, st: 'Por tomar', d: '', titulo: 'Sin muestra', sub: 'AN-03', info: 'Sin envío', detalle: 'La ficha exige informe externo', accion: p.puede ? 'Registrar muestra' : 'Consultar', main: p.puede, abre: { t: 'tomar', lote: id }, kg: kg(id) })),
    ...p.muestras.filter((m) => !m.archivada_en).map((m): Item => { const i = actual(m, p.informes); return { k: m.id, lote: m.lote_id, st: estadoMuestra(m, p.hoy), d: aLocal(m.tomada_en).slice(0, 10), titulo: m.codigo, sub: m.contramuestra_de ? `Contramuestra de ${mu.get(m.contramuestra_de)?.codigo ?? '—'}` : m.referencia, info: m.envio?.laboratorio ?? 'Sin envío', detalle: i ? i.numero : m.envio?.entrega_prevista ? `Plazo ${dia(m.envio.entrega_prevista)}` : `Toma ${dia(m.tomada_en)}`, extra: i && !i.validado_en ? 'Por validar' : undefined, accion: i ? 'Ver informe' : !p.puede ? 'Consultar' : m.envio ? 'Cargar informe' : 'Registrar envío', main: !i && p.puede, abre: i ? { t: 'informe', i: i.id, m: m.id } : { t: 'muestra', m: m.id }, kg: m.kg }; }),
  ];
  if (tab === 'informes') return p.informes.flatMap((i) => i.resultados.map((r): Item => { const m = r.muestra_id ? mu.get(r.muestra_id) : undefined; return { k: `${i.id}${r.muestra_id}`, lote: m?.lote_id ?? i.anterior ?? '', st: i.sustituido || m?.archivada_en ? 'Sustituido' : i.falta.length ? 'Respaldo incompleto' : conclu(r), d: i.fecha ?? '', titulo: i.numero, sub: i.anterior ? 'Registrado en la ficha del lote' : `v${i.version} · ${m?.codigo ?? '—'}`, info: i.laboratorio, detalle: dia(i.fecha), extra: i.sustituido ? undefined : i.falta.length ? `Resultado: ${conclu(r).toLowerCase()}` : i.anterior ? 'Registro anterior' : i.validado_en ? 'Validado' : 'Por revisar', accion: 'Revisar', abre: { t: 'informe', i: i.id, m: r.muestra_id }, kg: m?.kg ?? kg(i.anterior ?? '') }; }));
  return [
    ...p.porCertificar.map((id): Item => { const lib = p.lotes[id]?.estado === 'liberado'; return { k: `b${id}`, lote: id, st: lib && !p.revision[id] ? 'Por emitir' : 'Pendiente', d: '', titulo: 'Sin emitir', sub: p.lotes[id]?.ubicacion ?? 'AN-03', info: lib ? (p.revision[id] ? 'Revisión requerida' : 'Liberado') : 'Sin liberación', detalle: 'AN-03', accion: 'Revisar', abre: { t: 'borrador', lote: id }, kg: kg(id) }; }),
    ...p.certificados.map((c): Item => ({ k: c.id, lote: c.lote_id, st: estadoCert(c), d: aLocal(c.emitido_en).slice(0, 10), titulo: c.numero, sub: dia(c.emitido_en), info: 'Calidad', detalle: `Versión ${c.version}`, extra: p.revision[c.lote_id] ? 'Lote con revisión requerida' : undefined, accion: 'Ver certificado', abre: { t: 'cert', c: c.id }, kg: c.contenido?.kg ?? kg(c.lote_id) })),
  ];
}
/** Qué se abre al llegar con un enlace de otra pantalla. */
function inicial(p: Props): Abre {
  if (p.certificado && p.certificados.some((c) => c.id === p.certificado)) return { t: 'cert', c: p.certificado };
  if (p.informe && p.informes.some((i) => i.id === p.informe)) return { t: 'informe', i: p.informe, m: p.muestra };
  const abrirM = (m: MuestraLab): Abre => { const i = actual(m, p.informes); return i ? { t: 'informe', i: i.id, m: m.id } : { t: 'muestra', m: m.id }; };
  const m = p.muestra && p.muestras.find((x) => x.id === p.muestra); if (m) return abrirM(m);
  if (!p.lote || !p.lotes[p.lote]) return null;
  if (p.vista === 'certificados') { const c = p.certificados.find((x) => x.lote_id === p.lote && ['Vigente', 'Histórico'].includes(estadoCert(x))); return c ? { t: 'cert', c: c.id } : { t: 'borrador', lote: p.lote }; }
  const s = p.muestras.filter((x) => x.lote_id === p.lote && !x.archivada_en); const x = s.find((y) => y.contramuestra_de && !actual(y, p.informes)?.validado_en) ?? s[0];
  if (x) return abrirM(x); const a = p.informes.find((i) => i.anterior === p.lote && !i.sustituido);
  return a ? { t: 'informe', i: a.id, m: null } : { t: 'tomar', lote: p.lote };
}

export default function Laboratorio(p: Props) {
  const ir = useIr('/calidad/laboratorio'); const [ab, setAb] = useState<Abre>(() => inicial(p));
  const tab: Tab = (['muestras', 'informes', 'certificados'] as Tab[]).find((x) => x === p.vista) ?? 'muestras';
  const cerrar = () => { setAb(null); if (p.lote || p.muestra || p.informe || p.certificado) ir({ vista: tab === 'muestras' ? null : tab }); };
  const c = { ...p, abrir: setAb, cerrar }; const m = ab && 'm' in ab && ab.m ? p.muestras.find((x) => x.id === ab.m) : undefined;
  return <Marco vista={4} valor={tab} poner={(t) => ir(t === 'muestras' ? {} : { vista: t })} pestanas={(Object.keys(NOMBRE) as Tab[]).map((t) => ({ id: t, nombre: NOMBRE[t] }))}>
    <Titulo texto="Laboratorio y certificados" bajada={BAJADA[tab]}><BotonGuia /></Titulo>
    <Tabla key={tab} tab={tab} l={items(p, tab)} p={p} abrir={setAb} />
    {ab?.t === 'tomar' && <ConLote id={ab.lote} p={p} cerrar={cerrar}>{(f, l) => (f.impedido === undefined || p.puede) && p.puede && !['rechazado', 'en_reproceso'].includes(f.estado) ? <FormaMuestraLote lote={{ ...l, version: f.version }} tolerancia={p.tolerancia} cerrar={cerrar} titulo="Registrar muestra" /> : <Caja titulo="Sin muestra" cerrar={cerrar}><Meta l={l} p={p} /></Caja>}</ConLote>}
    {ab?.t === 'contra' && m && <ConLote id={m.lote_id} p={p} cerrar={cerrar}>{(f, l) => <FormaMuestraLote lote={{ ...l, version: f.version }} contra={m} tolerancia={p.tolerancia} cerrar={cerrar} />}</ConLote>}
    {ab?.t === 'muestra' && m && <Muestra key={m.id} m={m} c={c} />}
    {ab?.t === 'informe' && <VerInforme key={ab.i} i={p.informes.find((x) => x.id === ab.i)!} m={m} c={c} />}
    {ab?.t === 'corregir' && <FormaInforme i={p.informes.find((x) => x.id === ab.i)} ms={p.informes.find((x) => x.id === ab.i)!.resultados.map((r) => p.muestras.find((x) => x.id === r.muestra_id)!)} c={c} />}
    {ab?.t === 'borrador' && <Borrador lote={ab.lote} c={c} />}
    {ab?.t === 'cert' && <VerCertificado x={p.certificados.find((x) => x.id === ab.c)!} c={c} />}
    {ab?.t === 'anular' && <Anular x={p.certificados.find((x) => x.id === ab.c)!} cerrar={cerrar} />}
  </Marco>;
}
type C = Props & { abrir: (a: Abre) => void; cerrar: () => void };

function BotonGuia() {
  const { preguntar } = useMarco();
  return <button type="button" onClick={() => preguntar({ titulo: 'Guía de Laboratorio', cuerpo: <><p>La muestra se registra una vez, con su hora real y lo que cubre. Después se anotan el envío y el informe con su respaldo original.</p><p>Un mismo documento puede respaldar varias muestras del mismo laboratorio: ábralo desde una y agregue las otras.</p><p>Validar confirma la transcripción. El dictamen corresponde a Producto terminado y el certificado se emite solo con ese dictamen vigente.</p><p>Corregir o anular conserva el original y revisa únicamente los lotes que ese documento respalda.</p></> })}>Guía</button>;
}

function Tabla({ tab, l, p, abrir }: { tab: Tab; l: Item[]; p: Props; abrir: (a: Abre) => void }) {
  const vacio = { q: '', prod: '', st: '', d: '' }; const [f, setF] = useState(vacio); const [tope, setTope] = useState(100);
  const prod = (x: Item) => p.lotes[x.lote]?.producto ?? '—'; const pone = (k: keyof typeof vacio) => (e: { target: { value: string } }) => setF((x) => ({ ...x, [k]: e.target.value }));
  const v = l.filter((x) => (!f.prod || prod(x) === f.prod) && (!f.st || x.st === f.st) && (!f.d || x.d === f.d) && coincide(f.q, x.titulo, x.sub, x.info, x.detalle, p.lotes[x.lote]?.codigo));
  const op = (a: string[]) => [...new Set(a)].sort().map((x) => <option key={x}>{x}</option>);
  return <article><div className="filters"><label>Buscar<input type="search" placeholder="Lote, muestra o número" value={f.q} onChange={pone('q')} /></label><label>Producto<select value={f.prod} onChange={pone('prod')}><option value="">Todos</option>{op(l.map(prod))}</select></label><label>Estado<select value={f.st} onChange={pone('st')}><option value="">Todos</option>{op(l.map((x) => x.st))}</select></label><label>{{ muestras: 'Toma', informes: 'Informe', certificados: 'Emisión' }[tab]}<input type="date" value={f.d} onChange={pone('d')} /></label></div>
    <div className="row"><h2 className="grow">{NOMBRE[tab]} <small>{v.length} {v.length === 1 ? 'registro' : 'registros'}{tab === 'informes' ? ` · ${new Set(v.map((x) => x.titulo + x.info)).size} documentos` : ''}</small></h2><small>{dia(p.hoy)} · Yacuiba</small><button type="button" onClick={() => setF(vacio)}>Limpiar</button></div>
    <div className="item head"><div>{{ muestras: 'Muestra', informes: 'Informe', certificados: 'Certificado' }[tab]}</div><div>Producto y lote</div><div>{tab === 'certificados' ? 'Dictamen / origen' : 'Laboratorio'}</div><div>Estado</div><div>Acción</div></div>
    {v.slice(0, tope).map((x) => <div className="item" key={x.k}><div><strong>{x.titulo}</strong><small>{x.sub}</small></div><div><b>{prod(x)}</b><small>{p.lotes[x.lote]?.codigo ?? '—'} · {kilos(x.kg)}</small></div><div>{x.info}<small>{x.detalle}</small></div><div><Etiqueta t={x.st} />{x.extra && <small>{x.extra}</small>}</div><button type="button" className={x.main ? 'main' : undefined} onClick={() => abrir(x.abre)}>{x.accion}</button></div>)}
    {!v.length && <div className="hint">{l.length ? 'Sin coincidencias. Pruebe con otro filtro.' : 'Sin registros.'}</div>}{v.length > tope && <button type="button" onClick={() => setTope(tope + 200)}>Ver más ({v.length - tope})</button>}</article>;
}

const Par = ({ a, b }: { a: ReactNode; b: ReactNode }) => <div className="line"><div>{a}</div><b>{b}</b></div>;
function Caja({ titulo, cerrar, bloqueado, children }: { titulo: string; cerrar: () => void; bloqueado?: boolean; children: ReactNode }) {
  return <Dialogo titulo={titulo} cerrar={cerrar} encabezado={false} bloqueado={bloqueado}><div className="row"><h2 className="grow">{titulo}</h2><button type="button" disabled={bloqueado} onClick={cerrar}>Volver</button></div>{children}</Dialogo>;
}
/** La ficha vigente del lote (versión y huella) se pide al abrir: nada se guarda sobre datos viejos. */
function ConLote({ id, p, cerrar, children }: { id: string; p: Props; cerrar: () => void; children: (f: FichaLote, l: LoteLab) => ReactNode }) {
  const [f, setF] = useState<FichaLote | null>(null), [error, setError] = useState('');
  useEffect(() => { let v = true; llamar<FichaLote>('ana_lote', { p_lote: id }).then((r) => { if (v) { if (r.ok) setF(r.datos); else setError(r.mensaje); } }, () => v && setError('No hay conexión.')); return () => { v = false; }; }, [id]);
  return f && p.lotes[id] ? <>{children(f, p.lotes[id])}</> : <Caja titulo="Cargando el lote" cerrar={cerrar}><p>{error || 'Un momento…'}</p></Caja>;
}
function Meta({ l, m, p }: { l: LoteLab | undefined; m?: MuestraLab; p: Props }) {
  const quien = (x: string | null | undefined) => (x && p.nombres[x]) || 'Sin nombre registrado'; const o = m?.contramuestra_de ? p.muestras.find((x) => x.id === m.contramuestra_de) : undefined;
  return <><div className="meta"><b>{l?.codigo ?? '—'} · {l?.producto ?? '—'}</b><p>{[m ? `${m.codigo} · ${m.referencia}` : null, l?.ubicacion].filter(Boolean).join(' · ') || 'Sin ubicación'}</p>{m ? <>{kilos(m.kg)} representados de {kilos(l?.kg)} · Toma {momento(m.tomada_en)}{o && <small>Contramuestra de {o.codigo}</small>}</> : kilos(l?.kg)}</div>
    {m && !m.vigente && !m.archivada_en && <div className="hint warn">El lote recibió producción después de esta muestra. No cubre la versión vigente.</div>}{m && !m.cubre_lote && <div className="hint warn">Cobertura parcial: {m.cobertura_nota}</div>}{m?.archivada_en && <div className="hint">Archivada {dia(m.archivada_en)} · {m.archivada_motivo}</div>}
    <details><summary>Origen y seguimiento</summary>{m && <Par a="Muestra registrada" b={`${momento(m.creado_en)} · ${quien(m.usuario)}`} />}{m?.tardio_motivo && <Par a="Registro tardío" b={m.tardio_motivo} />}{m?.motivo && <Par a="Motivo" b={m.motivo} />}{m?.envio && <><Par a="Envío" b={`${dia(m.envio.enviado_en)} · ${quien(m.envio.usuario)}`} /><Par a="Plazo" b={m.envio.entrega_prevista ? dia(m.envio.entrega_prevista) : 'Sin plazo anotado'} /></>}{l && <div className="row" style={{ margin: '10px 0' }}><Link className="bt" href={`/calidad/terminado?lote=${l.id}`}>Ver en Producto terminado</Link></div>}</details></>;
}
const Valores = ({ r }: { r: Resultado }) => Object.keys(r.valores).length ? <>{r.limites.filter((l) => r.valores[l.id] !== undefined || l.obligatorio).map((l) => <Par key={l.id} a={<>{l.nombre}<small>{limite(l)}</small></>} b={<span className={fueraDe(l, r.valores[l.id] ?? null) ? 'bad' : undefined}>{valorTexto(r.valores[l.id], l.unidad)}</span>} />)}{!r.limites.length && Object.entries(r.valores).map(([k, v]) => <Par key={k} a={/^[0-9a-f-]{36}$/.test(k) ? 'Parámetro retirado de la ficha' : k} b={valorTexto(v)} />)}</> : <div className="hint warn">Respaldo documental sin resultados. No acredita un análisis.</div>;

function Muestra({ m, c }: { m: MuestraLab; c: C }) {
  if (m.envio && c.puede && !m.archivada_en) return <FormaInforme ms={[m]} c={c} />;
  return m.envio || !c.puede || m.archivada_en ? <Caja titulo="Seguimiento" cerrar={c.cerrar}><Meta l={c.lotes[m.lote_id]} m={m} p={c} /><Par a="Laboratorio" b={m.envio?.laboratorio ?? 'Por asignar'} /></Caja> : <FormaEnvio m={m} c={c} />;
}
function FormaEnvio({ m, c }: { m: MuestraLab; c: C }) {
  const uid = useUid(); const guardar = useGuardar(); const labs = [...new Set([...c.muestras.map((x) => x.envio?.laboratorio), ...c.informes.filter((i) => !i.anterior || i.laboratorio !== 'Laboratorio sin anotar').map((i) => i.laboratorio)].filter((x): x is string => !!x))].sort();
  const [f, setF] = useState({ lab: '', sent: c.hoy, due: '' }), [error, setError] = useState(''), [va, setVa] = useState(false); const pone = (k: keyof typeof f) => (e: { target: { value: string } }) => { setError(''); setF((x) => ({ ...x, [k]: e.target.value })); };
  return <Caja titulo="Registrar envío" cerrar={c.cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => { e.preventDefault(); if (va) return; if (f.lab.trim().length < 2) return setError('Indique el laboratorio.'); if (!f.sent || f.sent > c.hoy) return setError('Revise la fecha del envío.'); if (!f.due || f.due < f.sent) return setError('Revise la fecha de entrega.'); setVa(true); const r = await guardar('ana_envio_registrar', { p_muestra: m.id, p_datos: { uid, laboratorio: f.lab.trim(), enviado_en: f.sent, entrega_prevista: f.due } }, `Muestra ${m.codigo} enviada.`); if (r) { setError(r); setVa(false); } else c.cerrar(); }}>
    <Meta l={c.lotes[m.lote_id]} m={m} p={c} /><label>Laboratorio *<input list="an-labs" maxLength={80} value={f.lab} placeholder="Nombre del laboratorio" onChange={pone('lab')} /><datalist id="an-labs">{labs.map((x) => <option key={x} value={x} />)}</datalist></label>
    <div className="grid two"><label>Envío *<input type="date" min={aLocal(m.tomada_en).slice(0, 10)} max={c.hoy} value={f.sent} onChange={pone('sent')} /></label><label>Entrega prevista *<input type="date" min={f.sent} value={f.due} onChange={pone('due')} /></label></div><Pie error={error} va={va} volver={c.cerrar} boton="Confirmar envío" /></form></Caja>;
}

const norma = (t: string) => t.toLowerCase().replace(/\s/g, '');
/** LAB-105, lab 105 y Lab105 son el mismo documento. */
const numeroNorma = (t: string) => t.toUpperCase().replace(/[^\p{L}\p{N}]/gu, '');
function FormaInforme({ i, ms, c }: { i?: Informe; ms: MuestraLab[]; c: C }) {
  const uid = useUid(); const guardar = useGuardar(); const lab = i?.laboratorio ?? ms[0]!.envio!.laboratorio;
  const otras = i ? [] : c.muestras.filter((x) => x.id !== ms[0]!.id && x.envio && norma(x.envio.laboratorio) === norma(lab) && !actual(x, c.informes) && !x.archivada_en);
  const [f, setF] = useState({ num: i?.numero ?? '', fecha: i?.fecha ?? '', motivo: '' }), [v, setV] = useState<Record<string, Record<string, string>>>(() => Object.fromEntries(ms.map((m) => [m.id, valoresParaCampos(i?.resultados.find((r) => r.muestra_id === m.id)?.valores ?? {})]))), [mas, setMas] = useState<string[]>([]), [arch, setArch] = useState<File[]>([]), [ok, setOk] = useState(false), [error, setError] = useState(''), [va, setVa] = useState(false);
  const todas = [...ms, ...otras.filter((x) => mas.includes(x.id))]; const pars = (m: MuestraLab) => c.parametros[c.lotes[m.lote_id]?.plantilla ?? ''] ?? [];
  const campos = (m: MuestraLab) => <div key={m.id}><h3>{m.codigo} · {c.lotes[m.lote_id]?.codigo} · {kilos(m.kg)}</h3>{pars(m).length ? <div className="grid two">{pars(m).map((x) => <label key={x.id}>{x.nombre}{x.unidad ? ` (${x.unidad})` : ''}{x.tipo === 'numero' ? <input inputMode="decimal" autoComplete="off" placeholder="Pendiente" value={v[m.id]?.[x.id] ?? ''} onChange={(e) => { setError(''); setV((y) => ({ ...y, [m.id]: { ...y[m.id], [x.id]: e.target.value } })); }} /> : <select value={v[m.id]?.[x.id] ?? ''} onChange={(e) => { setError(''); setV((y) => ({ ...y, [m.id]: { ...y[m.id], [x.id]: e.target.value } })); }}><option value="">Pendiente</option><option value="true">Sí</option><option value="false">No</option></select>}<small>{limite(x)}{x.obligatorio ? '' : ' · Opcional'}</small></label>)}</div> : <div className="hint warn">La ficha de este producto no tiene parámetros de laboratorio.</div>}</div>;
  const enviar = async (e: FormEvent) => {
    e.preventDefault(); if (va) return; const mal = todas.flatMap((m) => pars(m).filter((x) => x.tipo === 'numero' && (v[m.id]?.[x.id] ?? '').trim() && !Number.isFinite(leer(v[m.id]![x.id])!)).map((x) => `${x.nombre} de ${m.codigo}`)); const sin = todas.find((m) => !pars(m).some((x) => (v[m.id]?.[x.id] ?? '').trim())); const n = numeroNorma(f.num);
    const er = !n ? 'Falta el número.' : !i && c.informes.some((x) => !x.anterior && norma(x.laboratorio) === norma(lab) && numeroNorma(x.numero) === n) ? 'Informe ya registrado. Consulte la versión existente.' : !f.fecha || f.fecha > c.hoy ? 'Revise la fecha del informe.' : todas.some((m) => f.fecha < m.envio!.enviado_en) ? 'El informe es anterior al envío.' : !i && !arch.length ? 'Adjunte el respaldo original, en PDF o imagen.' : mal.length ? `No es un número: ${mal.join(', ')}.` : sin ? `Faltan resultados de ${sin.codigo}. El respaldo solo no constituye un análisis.` : i && f.motivo.trim().length < 5 ? 'Escriba el motivo de la corrección.' : !ok ? 'Confirme que el documento identifica cada muestra y su cantidad.' : null;
    if (er) return setError(er); setVa(true); let rutas = i?.archivos ?? []; try { if (arch.length) rutas = [...rutas, ...await subirRespaldo(ms[0]!.lote_id, 'lab', arch)]; } catch (x) { setError(mensajeFallo(x, 'No se pudo subir el respaldo. Sus datos siguen en el formulario.')); return setVa(false); }
    const r = await guardar('ana_informe_registrar', { p_datos: { uid, numero: f.num.trim(), fecha: f.fecha, alcance: true, archivos: rutas, corrige_id: i?.id ?? null, motivo: f.motivo.trim() || null, muestras: todas.map((m) => ({ muestra_id: m.id, valores: Object.fromEntries(pars(m).filter((x) => (v[m.id]?.[x.id] ?? '').trim()).map((x) => [x.id, v[m.id]![x.id]!.trim()])) })) } }, 'Informe guardado. Calidad debe revisar los resultados.');
    if (r) { setError(r); setVa(false); } else c.cerrar();
  };
  return <Caja titulo={i ? 'Corregir informe' : 'Registrar informe'} cerrar={c.cerrar} bloqueado={va}><form noValidate onSubmit={enviar}><Meta l={c.lotes[ms[0]!.lote_id]} m={ms[0]} p={c} /><Par a="Laboratorio" b={lab} />
    <div className="grid two"><label>N.º de informe *<input maxLength={36} value={f.num} readOnly={!!i} onChange={(e) => { setError(''); setF({ ...f, num: e.target.value }); }} /></label><label>Fecha del informe *<input type="date" min={ms[0]!.envio?.enviado_en} max={c.hoy} value={f.fecha} onChange={(e) => { setError(''); setF({ ...f, fecha: e.target.value }); }} /></label></div>
    <Archivos texto={i ? 'Respaldo corregido · Se suma al original' : 'Respaldo original · PDF o imagen *'} valor={arch} poner={setArch} ocupado={va} /><hr />{ms.map(campos)}
    {otras.length > 0 && <details><summary>Otra muestra en el mismo informe</summary>{otras.map((x) => <div key={x.id}><label className="tick"><input type="checkbox" checked={mas.includes(x.id)} onChange={(e) => setMas((y) => (e.target.checked ? [...y, x.id] : y.filter((z) => z !== x.id)))} />{x.codigo} · {c.lotes[x.lote_id]?.producto} · {c.lotes[x.lote_id]?.codigo}</label>{mas.includes(x.id) && campos(x)}</div>)}</details>}
    {i && <><label>Motivo obligatorio *<input maxLength={180} value={f.motivo} onChange={(e) => { setError(''); setF({ ...f, motivo: e.target.value }); }} /></label><div className="hint warn">Se conserva el original y se revisan los dictámenes y certificados relacionados con este documento.</div></>}
    <label className="tick"><input type="checkbox" checked={ok} onChange={(e) => { setError(''); setOk(e.target.checked); }} />El documento identifica cada muestra y la cantidad indicada.</label><small>Un campo vacío queda pendiente.</small><Pie error={error} va={va} volver={c.cerrar} boton={i ? 'Guardar nueva versión' : 'Guardar informe'} /></form></Caja>;
}

function VerInforme({ i, m, c }: { i: Informe; m?: MuestraLab; c: C }) {
  const guardar = useGuardar(); const [ok, setOk] = useState(false), [error, setError] = useState(''), [va, setVa] = useState(false); const mu = (id: string | null) => c.muestras.find((x) => x.id === id);
  const r = i.resultados.find((x) => x.muestra_id === (m?.id ?? null)) ?? i.resultados[0]!; const s = m ?? mu(r.muestra_id); const lote = c.lotes[s?.lote_id ?? i.anterior ?? '']; const viejo = i.sustituido || !!s?.archivada_en; const g = conclu(r); const vivo = !viejo && !i.anterior;
  const validable = vivo && c.autoriza && !i.validado_en; const contra = vivo && c.puede && g === 'Fuera de límite' && s && !s.contramuestra_de && !c.muestras.some((x) => x.contramuestra_de === s.id && !x.archivada_en);
  return <Caja titulo={`${i.numero} · v${i.version}`} cerrar={c.cerrar} bloqueado={va}><Meta l={lote} m={s} p={c} /><div className="row sub"><Etiqueta t={viejo ? 'Sustituido' : g} /> {i.falta.length > 0 && !viejo && <><Etiqueta t="Respaldo incompleto" /> </>}{i.anterior ? 'Registrado antes de este módulo' : i.validado_en ? `Validado por ${(i.validado_por && c.nombres[i.validado_por]) || 'Calidad'} · ${momento(i.validado_en)}` : 'Sin validar'}</div>
    {i.falta.length > 0 && !viejo && <div className="hint warn"><b>Respaldo incompleto</b><div>Falta: {i.falta.join(', ')}.</div><small>El resultado, el informe y el documento adjunto son cosas distintas: uno no reemplaza a otro.</small></div>}
    <Par a={i.laboratorio} b={dia(i.fecha)} /><div className="line"><div>Respaldo</div><Respaldos rutas={i.archivos} /></div><Valores r={r} /><small>{r.ficha ? `Ficha técnica v${r.ficha}` : 'Límites con los que se registró'} · Registró {(i.usuario && c.nombres[i.usuario]) || 'sin nombre'} · {momento(i.creado_en)}</small>
    {i.correccion_motivo && <div className="hint warn">Corrección · {i.correccion_motivo}</div>}{i.nota && <div className="hint">{i.nota}</div>}
    {i.resultados.length > 1 && <><h3>Otras muestras del documento</h3>{i.resultados.filter((x) => x !== r).map((x) => { const y = mu(x.muestra_id); return <details key={x.muestra_id}><summary>{c.lotes[y?.lote_id ?? '']?.codigo} · {kilos(y?.kg)} · {conclu(x)}</summary><Valores r={x} /></details>; })}</>}
    <div className="row sub">{c.informes.filter((x) => x.id !== i.id && !x.anterior && !i.anterior && x.numero === i.numero && x.laboratorio === i.laboratorio).map((x) => <button type="button" key={x.id} onClick={() => c.abrir({ t: 'informe', i: x.id, m: s?.id ?? null })}>Ver v{x.version}</button>)}{vivo && c.puede && <button type="button" onClick={() => c.abrir({ t: 'corregir', i: i.id })}>Corregir</button>}{contra && <button type="button" onClick={() => c.abrir({ t: 'contra', m: s!.id })}>Contramuestra</button>}{!viejo && lote && !s?.contramuestra_de && <button type="button" onClick={() => c.abrir({ t: 'borrador', lote: lote.id })}>Revisar certificado</button>}</div>
    {validable && <><label className="tick"><input type="checkbox" checked={ok} onChange={(e) => { setError(''); setOk(e.target.checked); }} />Contrasté todos los resultados del informe con el respaldo original.</label><div className="hint">Validar confirma la transcripción. El dictamen corresponde a Producto terminado.</div><Pie error={error} va={va} volver={c.cerrar} boton="Validar informe" accion={async () => { if (va) return; if (!ok) return setError('Confirme que contrastó los resultados.'); setVa(true); const x = await guardar('ana_informe_validar', { p_informe: i.id, p_confirma: true }, 'Informe validado. Se conserva la evaluación de cada muestra.'); if (x) { setError(x); setVa(false); } else c.cerrar(); }} /></>}
  </Caja>;
}

function Papel({ num, fecha, lote, producto, kg, r, pie }: { num: string; fecha: string; lote: string; producto: string; kg: number | null | undefined; r: NonNullable<Respaldo['resultados']>; pie: string }) {
  const marca = `${useMarca()} · YACUIBA`; const inf = [...new Set(r.filter((x) => x.informe).map((x) => `${x.laboratorio ?? ''} · ${x.informe}`))];
  return <div className="paper"><b>{marca}</b><h2>Certificado de calidad</h2><p>{num} · {fecha}</p><h3>{producto} · {lote}</h3><Par a="Alcance" b={kilos(kg)} />{inf.length > 0 && <Par a="Informe" b={inf.join(', ')} />}{r.filter((x) => x.valor !== null && x.valor !== undefined).map((x, i) => <Par key={i} a={<>{x.nombre}{x.etapa ? ` · ${x.etapa}` : ''}<small>{limite(x)}</small></>} b={valorTexto(x.valor, x.unidad)} />)}<small>{pie}</small></div>;
}
interface VerCert { estado: string; falta: string[]; huella: string; numero: string | null; vigente: string | null; evaluacion: FilaEvaluacion[]; revision?: { motivo: string; lote_id: string; lote: string }[]; dictamen: { en: string; usuario: string | null; motivo: string | null } | null }
function Borrador({ lote, c }: { lote: string; c: C }) {
  const uid = useUid(); const guardar = useGuardar(); const l = c.lotes[lote]!; const [d, setD] = useState<VerCert | null>(null), [ok, setOk] = useState(false), [error, setError] = useState(''), [va, setVa] = useState(false);
  useEffect(() => { let v = true; llamar<VerCert>('ana_certificado_ver', { p_lote: lote }).then((r) => { if (v) { if (r.ok) setD(r.datos); else setError(r.mensaje); } }, () => v && setError('No hay conexión.')); return () => { v = false; }; }, [lote]);
  const cert = d && (d.estado === 'emitido' || d.estado === 'historico') ? c.certificados.find((x) => x.lote_id === lote && ['Vigente', 'Histórico'].includes(estadoCert(x))) : null; if (cert) return <VerCertificado x={cert} c={c} />;
  const listo = !!d && !d.falta.length; const inf = c.informes.find((i) => !i.sustituido && (i.anterior === lote || i.resultados.some((r) => c.muestras.find((m) => m.id === r.muestra_id)?.lote_id === lote))); const t3 = d && tresDelCertificado(d.evaluacion, d.falta, inf?.falta ?? []);
  return <Caja titulo="Revisión del certificado" cerrar={c.cerrar} bloqueado={va}><Meta l={l} p={c} />{!d ? <p>{error || 'Un momento…'}</p> : <>
    {t3 && <><Par a="Resultado analítico" b={<Etiqueta t={t3.resultado} />} /><Par a="Respaldo documental" b={<Etiqueta t={t3.respaldo} />} /><Par a="Aptitud para certificar" b={<Etiqueta t={t3.aptitud} />} /></>}
    {listo ? <Papel num={d.numero ?? 'BORRADOR'} fecha="Borrador" lote={l.codigo} producto={l.producto} kg={l.kg} r={d.evaluacion.map((e) => ({ ...e, informe: null, laboratorio: null, lote: l.codigo }))} pie={`Dictamen ${momento(d.dictamen?.en)} · ${(d.dictamen?.usuario && c.nombres[d.dictamen.usuario]) || 'Calidad'}`} /> : <div className="hint warn"><b>Emisión pendiente</b>{d.falta.map((x) => <div key={x}>{loQueFalta(x)}</div>)}{d.estado === 'anulado' && <div>El certificado anterior se anuló. Revise el dictamen antes de emitir otro.</div>}</div>}
    <div className="row sub">{inf && <button type="button" onClick={() => c.abrir({ t: 'informe', i: inf.id, m: null })}>Informe</button>}{!listo && <Link className="bt" href={`/calidad/terminado?lote=${lote}`}>Revisar en AN-03</Link>}</div>
    {listo && c.autoriza ? <><label className="tick"><input type="checkbox" checked={ok} onChange={(e) => { setError(''); setOk(e.target.checked); }} />Verifiqué lote, alcance, dictamen y resultados.</label><Pie error={error} va={va} volver={c.cerrar} boton="Emitir certificado" accion={async () => { if (va) return; if (!ok) return setError('Confirme la verificación.'); setVa(true); const r = await guardar('ana_certificado_emitir', { p_lote: lote, p_datos: { uid, confirma: true, evidencia: d.huella } }, 'Certificado emitido. Ábralo para imprimirlo.'); if (r) { setError(r); setVa(false); } else c.cerrar(); }} /></> : listo && <small>Lo emite una persona autorizada para Calidad.</small>}</>}</Caja>;
}
function VerCertificado({ x, c }: { x: Certificado; c: C }) {
  const uid = useUid(); const guardar = useGuardar(); const [t, setT] = useState(''), [error, setError] = useState(''), [va, setVa] = useState(false); const l = c.lotes[x.lote_id]; const st = estadoCert(x); const notas = c.notas.filter((n) => n.objeto_id === x.id); const r = x.contenido?.respaldo;
  const papel = r?.resultados ? <Papel num={x.numero} fecha={dia(x.emitido_en)} lote={x.contenido?.lote ?? l?.codigo ?? '—'} producto={x.contenido?.producto ?? l?.producto ?? '—'} kg={x.contenido?.kg ?? r.kg} r={r.resultados} pie={[r.ficha ? `Ficha ${r.ficha}` : null, r.motivo ? `Dictamen: ${r.motivo}` : null, `Emitió ${(x.emitido_por && c.nombres[x.emitido_por]) || 'Calidad'}`].filter(Boolean).join(' · ')} /> : <div className="hint warn">Sin versión digital de sus resultados. Conserve el original.</div>;
  const inf = c.informes.find((i) => !i.sustituido && (i.anterior === x.lote_id || i.resultados.some((z) => c.muestras.find((m) => m.id === z.muestra_id)?.lote_id === x.lote_id)));
  return <Caja titulo={x.numero} cerrar={c.cerrar} bloqueado={va}><Meta l={l} p={c} /><div className="sub"><Etiqueta t={st} /></div>{(x.anulado_motivo || x.sustituida_motivo) && <div className="hint warn">{x.anulado_motivo ? `Anulado ${momento(x.anulado_en)} · ${x.anulado_motivo}` : `Sin vigencia desde ${momento(x.sustituida_en)} · ${x.sustituida_motivo}`}</div>}
    {['Vigente', 'Histórico'].includes(st) ? papel : <details><summary>Original sin vigencia</summary>{papel}</details>}{st === 'Histórico' && <div className="hint">Emitido con las reglas anteriores a este módulo. Se conserva tal como salió, con sus límites de entonces.</div>}{c.revision[x.lote_id] && ['Vigente', 'Histórico'].includes(st) && <div className="hint warn"><b>El lote pide revisión antes de un nuevo despacho</b><div>{c.revision[x.lote_id]}.</div></div>}{notas.map((n) => <Par key={n.id} a={`Nota · ${momento(n.creado_en)}`} b={n.texto} />)}
    <div className="row sub">{['Vigente', 'Histórico'].includes(st) && l?.estado === 'liberado' && <Link className="bt main" href={`/lotes/${x.lote_id}/coa`}>Imprimir / Guardar PDF</Link>}{st === 'Vigente' && c.autoriza && <button type="button" onClick={() => c.abrir({ t: 'anular', c: x.id })}>Anular</button>}{inf && <button type="button" onClick={() => c.abrir({ t: 'informe', i: inf.id, m: null })}>Informe actual</button>}</div>
    {st === 'Histórico' && c.puede && x.id !== x.lote_id && <form noValidate onSubmit={async (e) => { e.preventDefault(); if (va) return; if (t.trim().length < 5) return setError('Escriba la nota.'); setVa(true); const er = await guardar('ana_nota_agregar', { p_datos: { uid, objeto: 'certificado', objeto_id: x.id, texto: t.trim() } }, 'Nota agregada. El original se conserva.'); if (er) { setError(er); setVa(false); } else c.cerrar(); }}><label>Nota histórica<input maxLength={300} value={t} placeholder="Regularización documental" onChange={(e) => { setError(''); setT(e.target.value); }} /></label><Pie error={error} va={va} volver={c.cerrar} boton="Añadir nota histórica" /></form>}</Caja>;
}
function Anular({ x, cerrar }: { x: Certificado; cerrar: () => void }) {
  const guardar = useGuardar(); const [t, setT] = useState(''), [error, setError] = useState(''), [va, setVa] = useState(false);
  return <Caja titulo={`Anular ${x.numero}`} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => { e.preventDefault(); if (va) return; if (t.trim().length < 5) return setError('Escriba el motivo.'); setVa(true); const r = await guardar('ana_certificado_anular', { p_certificado: x.id, p_motivo: t.trim() }, 'Anulado. Requiere revisar el dictamen antes de reemitir.'); if (r) { setError(r); setVa(false); } else cerrar(); }}><p>El original se conserva sin vigencia y el lote vuelve a evaluación.</p><label>Motivo obligatorio *<input maxLength={180} value={t} onChange={(e) => { setError(''); setT(e.target.value); }} /></label><Pie error={error} va={va} volver={cerrar} boton="Confirmar anulación" /></form></Caja>;
}
export type { LimiteMuestra };
