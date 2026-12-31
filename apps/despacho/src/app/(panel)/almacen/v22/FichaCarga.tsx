'use client';
import { Fragment, useEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { kg } from '@/lib/almacenes';
import { subirConAvance } from '@/lib/subir';
import { llamar } from './accion';
import { useMarco } from './Marco';
import { Cifra, Dato, Momento, Numero, aIso, ahoraBo, locales } from './piezas';
import { cuantos, nombres, pesoDe, type Existencia } from './Preparacion';
import type { Cuadrilla, DocumentoCarga, Ficha, LoteLibre } from './tiposCarga';

const PASOS = { exportacion: ['Identificación', 'Inspección', 'Lotes', 'Estibaje', 'Balanza', 'Cierre'], local: ['Retiro', 'Lotes', 'Estibaje y cierre'] };
const PUNTOS = [['limpieza', 'Limpieza'], ['carroceria', 'Carrocería'], ['contaminantes', 'Ausencia de contaminantes']] as const;
const MODOS = [['cuadrilla', 'Cuadrilla externa'], ['planta', 'Personal propio'], ['comprador', 'Comprador'], ['mecanizada', 'Mecanizada']] as const;
const HORAS = ['llegada', 'inicio', 'fin'];
interface Persona { modalidad: string; cuadrilla_id: string; responsable: string; cantidad: string }
const NADIE: Persona = { modalidad: '', cuadrilla_id: '', responsable: '', cantidad: '' };
type Campos = Record<string, string>;
interface Borrador { d: Campos; lotes: Campos; gente: Persona[]; mixta: boolean }
const claveLote = (l: { linea_id: string | null; lote_id: string; sector_id: string | null }) => `${l.linea_id ?? ''}|${l.lote_id}|${l.sector_id ?? ''}`;
const r2 = (n: number) => Math.round(n * 100) / 100, num = (t?: string) => Number((t ?? '').replace(',', '.')) || 0;

/** Lo ya guardado en la base, con la forma de los campos de la pantalla. */
function desde(f: Ficha): Borrador {
  const d: Campos = {}, g = f.datos;
  for (const [k, v] of Object.entries(g)) if (typeof v === 'string' || typeof v === 'number') d[k] = HORAS.includes(k) ? locales(String(v)) : String(v);
  if (g.puntos && typeof g.puntos === 'object') Object.assign(d, g.puntos);
  if (!d.llegada && f.llegada) d.llegada = locales(f.llegada);
  const gente = Array.isArray(g.participantes) ? (g.participantes as Partial<Persona>[]).map((p) => ({ modalidad: p.modalidad ?? '', cuadrilla_id: p.cuadrilla_id ?? '', responsable: p.responsable ?? '', cantidad: String(p.cantidad ?? '') })) : [{ ...NADIE }];
  return { d, gente, mixta: gente.length > 1, lotes: Object.fromEntries(f.apartados.map((a) => [claveLote(a), String(a.cantidad)])) };
}
const clave = (id: string) => `v22:carga:${id}`;

export default function FichaCarga({ inicial, x, salir, cerrada }: { inicial: Ficha | DocumentoCarga; x: { existencias: Existencia[] | null; base: Record<string, string>; cuadrillas: Cuadrilla[]; carga: boolean }; salir: (mensaje?: string) => void; cerrada: (ref: string) => void }) {
  const titulo = <><div className="row"><button type="button" onClick={() => salir()}>← Lista</button><b className="grow">{inicial.ref} · {inicial.cliente}</b></div></>;
  const l0 = inicial.lineas[0], cab = <div className="row"><h2>{nombres(inicial.lineas)}</h2><b>{inicial.lineas.length === 1 && l0 ? (l0.presentacion === 'granel' ? kg(l0.cantidad) : `${Number(l0.cantidad).toLocaleString('es-BO')} × ${kg(l0.kg_unidad)} · ${kg(pesoDe(inicial))}`) : `${cuantos(inicial.lineas)} · ${kg(pesoDe(inicial))}`}</b></div>;
  if (inicial.bloqueo || !('datos' in inicial)) return <>{titulo}<article className="shipping">{cab}<div className="hint warn">{inicial.bloqueo ?? 'Actualice la pantalla.'}</div></article></>;
  return <>{titulo}<article className="shipping">{cab}<Pasos f0={inicial as Ficha} x={x} salir={salir} cerrada={cerrada} /></article></>;
}

function Pasos({ f0, x, salir, cerrada }: { f0: Ficha; x: { existencias: Existencia[] | null; base: Record<string, string>; cuadrillas: Cuadrilla[]; carga: boolean }; salir: (m?: string) => void; cerrada: (ref: string) => void }) {
  const [f, setF] = useState(f0), [s, setS] = useState(f0.paso), { avisar, preguntar } = useMarco(), local = f.canal === 'local', pasos = PASOS[f.canal], final = s === pasos.length - 1, qLotes = local ? 1 : 2;
  const [b, setB] = useState<Borrador>(() => { const base = desde(f0); try { const g = JSON.parse(sessionStorage.getItem(clave(f0.prep)) ?? 'null') as (Borrador & { v: string }) | null; if (g && g.v === f0.version) return { d: g.d, lotes: g.lotes, gente: g.gente, mixta: g.mixta }; } catch { /* sin borrador */ } return base; });
  const [fallo, setFallo] = useState(''), [va, setVa] = useState(false), foto = useRef<File | null>(null), caja = useRef<HTMLDivElement>(null);
  useEffect(() => { try { sessionStorage.setItem(clave(f.prep), JSON.stringify({ ...b, v: f.version })); } catch { /* sin espacio */ } }, [b, f.prep, f.version]);
  const poner = (k: string, v: string) => { setFallo(''); setB((a) => ({ ...a, d: { ...a.d, [k]: v } })); }, d = b.d, hora = (k: string) => d[k] || ahoraBo();
  const texto = (k: string, n: string, op: { req?: boolean; max?: number; ayuda?: string } = {}) => <label>{n}<input value={d[k] ?? ''} required={op.req ?? true} maxLength={op.max ?? 80} placeholder={op.ayuda} onChange={(e) => poner(k, e.target.value)} /></label>;
  const elegir = (k: string, n: string, op: readonly (readonly [string, string])[]) => <label>{n}<select required value={d[k] ?? ''} onChange={(e) => poner(k, e.target.value)}><option value="">Elegir</option>{op.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>;
  const archivo = (n: string) => <label>{n}<input type="file" accept="image/*" onChange={(e) => { foto.current = e.target.files?.[0] ?? null; }} /></label>;

  const total = f.lineas.reduce((t, l) => t + Number(l.cantidad), 0), granel = f.lineas.every((l) => l.presentacion === 'granel'), sacosTotal = f.lineas.filter((l) => l.presentacion !== 'granel').reduce((t, l) => t + Number(l.cantidad), 0);
  const asignado = (id: string | null) => f.lotes.filter((l) => l.linea_id === id).reduce((t, l) => t + num(b.lotes[claveLote(l)]), 0), suma = f.lineas.reduce((t, l) => t + asignado(l.linea_id), 0), unidad = granel ? 'kg' : 'sacos';
  const externos = b.gente.reduce((t, p) => t + (p.modalidad === 'cuadrilla' ? (b.mixta ? num(p.cantidad) : sacosTotal) : 0), 0), repartidos = b.mixta ? b.gente.reduce((t, p) => t + num(p.cantidad), 0) : b.gente[0]?.modalidad ? sacosTotal : 0;
  const neto = num(d.bruto) - num(d.tara), pesoOk = neto > 0 && num(d.tara) > 0, nominal = pesoDe(f), dif = r2(neto - nominal), fuera = pesoOk && !!f.peso && sacosTotal > 0 && Math.abs(neto - nominal - Number(f.peso.envase)) > Number(f.peso.margen);
  const mismoPeso = String(f.datos.bruto ?? '') !== '' && Number(f.datos.bruto) === num(d.bruto) && Number(f.datos.tara) === num(d.tara) && String(f.datos.ticket ?? '') === (d.ticket ?? '').trim().toUpperCase();
  const falla = (t: string) => { setFallo(t); requestAnimationFrame(() => caja.current?.scrollIntoView({ block: 'nearest' })); };
  async function releer() { const r = await llamar<Ficha | null>('alm_preparacion_ver', { p_id: f.prep }); if (r.ok && r.datos) { setF(r.datos); return r.datos; } return null; }

  function repartir() {
    const n: Campos = {}, porLote = new Map<string, number>();
    for (const li of f.lineas) { let q = Number(li.cantidad); for (const l of f.lotes.filter((y) => y.linea_id === li.linea_id)) { const ya = porLote.get(l.lote_id) ?? 0, t = Math.max(0, Math.min(q, Number(l.libre), Number(l.lote_libre) - ya)); if (t > 0) { n[claveLote(l)] = String(t); porLote.set(l.lote_id, ya + t); q -= t; } } }
    setFallo(''); setB((a) => ({ ...a, lotes: n }));
  }
  async function seguir(e: FormEvent<HTMLFormElement>) {
    e.preventDefault(); if (va) return;
    if ([...e.currentTarget.querySelectorAll<HTMLInputElement>('[required]')].some((el) => !el.value.trim())) return falla('Complete los campos pendientes.');
    let datos: Record<string, unknown> = {};
    if (s === 0) datos = local ? { retiro: d.retiro, placa: d.placa ?? '', responsable: d.responsable, identificacion: d.identificacion, llegada: aIso(hora('llegada')) } : { identidad: d.identidad, llegada: aIso(hora('llegada')) };
    else if (!local && s === 1) datos = { puntos: { limpieza: d.limpieza, carroceria: d.carroceria, contaminantes: d.contaminantes }, observacion: d.observacion ?? '', evidencia: d.evidencia ?? '' };
    else if (s === qLotes) {
      if (f.lineas.some((l) => asignado(l.linea_id) !== Number(l.cantidad))) return falla('La suma de los lotes debe cubrir la cantidad exacta.');
      datos = { inicio: aIso(hora('inicio')), lineas: f.lotes.filter((l) => num(b.lotes[claveLote(l)]) > 0).map((l) => ({ linea_id: l.linea_id, lote_id: l.lote_id, sector_id: l.sector_id, cantidad: num(b.lotes[claveLote(l)]) })) };
    } else if (local || s === 3) {
      if (sacosTotal && num(d.contados) !== sacosTotal) return falla('Revise las horas y el conteo real.');
      if (b.mixta && repartidos !== sacosTotal) return falla('Cada participante debe ser distinto y la suma debe coincidir con la carga.');
      datos = { fin: aIso(hora('fin')), contados: d.contados ?? '', extra: d.extra ?? '', nota: d.nota ?? '', rotos: d.rotos || '0', reposicion: d.reposicion ?? '', participantes: b.gente.map((p) => ({ modalidad: p.modalidad, ...(p.modalidad === 'cuadrilla' ? { cuadrilla_id: p.cuadrilla_id } : { responsable: p.responsable.trim() }), ...(b.mixta ? { cantidad: num(p.cantidad) } : {}) })) };
    } else if (s === 4) { if (!pesoOk) return falla('La tara debe ser positiva y menor al bruto.'); datos = { ticket: (d.ticket ?? '').trim(), bruto: num(d.bruto), tara: num(d.tara) }; }
    else datos = { precintos: d.precintos, muestra: (d.muestra ?? '').trim(), evidencia_cierre: d.evidencia_cierre ?? '' };
    setVa(true); setFallo('');
    try {
      const cual = !local && s === 1 ? 'evidencia' : !local && final ? 'evidencia_cierre' : '';
      if (cual && foto.current) {
        const { prepararArchivo } = await import('@/lib/comprimir'), listo = await prepararArchivo(foto.current), ruta = `${f.mision_id}/${s === 1 ? 'insp' : 'cierre'}-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, () => {}); foto.current = null; datos[cual] = ruta; poner(cual, ruta);
      }
      const r = await llamar<{ estado: string; mensaje?: string }>('alm_preparacion_paso', { p_id: f.prep, p_paso: s, p_datos: datos, p_version: f.version });
      if (!r.ok) return falla(r.mensaje);
      const n = await releer();
      if (r.datos.estado !== 'ok') return falla(r.datos.mensaje ?? 'Revise este paso.');
      if (!n) return falla('El paso quedó guardado. Vuelva a la lista y abra la carga de nuevo.');
      avisar('');
      if (final) return confirmar(n);
      foto.current = null; setB((a) => ({ ...desde(n), d: { ...a.d, ...desde(n).d } })); setS(s + 1); window.scrollTo(0, 0);
    } catch (err) { falla(err instanceof Error && err.message && !/fetch|network/i.test(err.message) ? err.message : 'No hay conexión. Lo escrito sigue aquí: revise la señal y pulse de nuevo.'); } finally { setVa(false); }
  }
  function confirmar(n: Ficha) {
    const grupos = new Set(n.lineas.map((l) => x.base[l.producto_id] ?? l.producto_id)), queda = x.existencias ? x.existencias.filter((e) => grupos.has(e.grupo)).reduce((t, e) => t + e.kg, 0) - nominal : null;
    preguntar({ titulo: `Confirmar carga · ${n.ref}`, boton: 'Confirmar carga', cuerpo: <><p>{n.cliente} · {local && d.retiro === 'pie' ? 'Retiro a pie' : (local ? d.placa : n.placa) ?? 'Sin placa'}</p><Dato n="Sale de la nave">{cuantos(n.lineas)} · {kg(nominal)}</Dato>{queda != null && <Dato n="Queda en almacén">{kg(r2(queda))}</Dato>}<Dato n="Estibaje externo">{externos.toLocaleString('es-BO')} sacos</Dato><div className="hint">La carga quedará en patio hasta que Portería confirme la salida.</div></>,
      alAceptar: async () => { const r = await llamar('alm_preparacion_cerrar', { p_id: n.prep }); if (!r.ok) return r.mensaje; try { sessionStorage.removeItem(clave(n.prep)); } catch { /* nada */ } cerrada(n.ref + (n.turno > 0 ? `-R${n.turno}` : '')); } });
  }
  const liberar = () => preguntar({ titulo: `Liberar preparación · ${f.ref}`, boton: 'Liberar', cuerpo: <><p>Confirme que los sacos están en su ubicación original. No cambia el saldo del Kardex.</p><label>Motivo de liberación<input name="motivo" required minLength={5} maxLength={300} /></label><label>Responsable del retorno<input name="responsable" required minLength={3} maxLength={80} /></label><label className="mvCheck"><input type="checkbox" name="retorno" />Los sacos están de vuelta en su lugar</label></>,
    alAceptar: async (g) => { if (!g.get('retorno')) return 'Compruebe el retorno de los sacos antes de liberar.'; const r = await llamar('alm_preparacion_liberar', { p_id: f.prep, p_motivo: String(g.get('motivo')).trim(), p_responsable: String(g.get('responsable')).trim(), p_retorno: true }); if (!r.ok) return r.mensaje; try { sessionStorage.removeItem(clave(f.prep)); } catch { /* nada */ } salir('Preparación liberada. Historial actualizado.'); } });
  const autorizar = () => preguntar({ titulo: `Excepción de peso · ${f.ref}`, boton: 'Autorizar diferencia', cuerpo: <><p>Solo autoriza la diferencia de balanza. No reemplaza otros controles ni ajusta kilos.</p><label>Motivo de excepción<input name="motivo" required minLength={5} maxLength={200} /></label><label>Referencia de autorización<input name="referencia" required minLength={3} maxLength={80} /></label></>,
    alAceptar: async (g) => { const r = await llamar('alm_peso_autorizar', { p_id: f.prep, p_motivo: String(g.get('motivo')).trim(), p_referencia: String(g.get('referencia')).trim() }); if (!r.ok) return r.mensaje; await releer(); setFallo(''); avisar('Diferencia autorizada. Continúe con la carga.'); } });
  const persona = (i: number, c: Partial<Persona>) => { setFallo(''); setB((a) => ({ ...a, gente: a.gente.map((p, j) => (j === i ? { ...p, ...c } : p)) })); };
  const lotesDe = useMemo(() => f.lineas.map((li) => ({ li, lotes: f.lotes.filter((l) => l.linea_id === li.linea_id) })), [f]);

  let html: ReactNode;
  if (s === 0) html = <><div className="hint">{local ? f.condicion : [f.pedido && `Pedido ${f.pedido}`, f.condicion].filter(Boolean).join(' · ')}{local ? '' : `. Placa ${f.placa ?? 'por asignar'} · ${f.conductor ?? 'Conductor por asignar'}`}</div>
    <div className="grid">{local ? <>{elegir('retiro', 'Modalidad de retiro', [['vehiculo', 'Vehículo'], ['pie', 'A pie']])}{d.retiro !== 'pie' && texto('placa', 'Placa', { max: 20 })}{texto('responsable', 'Responsable del retiro')}{texto('identificacion', 'Referencia de identificación')}</> : elegir('identidad', 'Placa y conductor', [['coincide', 'Coinciden'], ['no', 'No coinciden']])}
      <Momento texto="Llegada · hora de Bolivia" valor={hora('llegada')} poner={(v) => poner('llegada', v)} /></div></>;
  else if (!local && s === 1) html = <><div className="grid">{PUNTOS.map(([k, n]) => <Fragment key={k}>{elegir(k, n, [['conforme', 'Conforme'], ['observado', 'Observado'], ['rechazado', 'Rechazado']])}</Fragment>)}{texto('observacion', 'Observación · si corresponde', { req: false, max: 300 })}{archivo('Evidencia · opcional')}</div>{d.evidencia && <small>Evidencia guardada.</small>}</>;
  else if (s === qLotes) html = <><h3>{granel ? 'Asignar kilogramos' : 'Asignar sacos completos'}</h3><p>Solo lotes habilitados de {nombres(f.lineas).toLowerCase()}{f.lineas.length === 1 && !granel ? ` en envases de ${kg(f.lineas[0]!.kg_unidad)}` : ''}. {granel ? '' : 'Los parciales permanecen en origen. '}Al continuar se {granel ? 'aparta la cantidad' : 'apartan los sacos'}.</p>
    {lotesDe.map(({ li, lotes }) => <div key={li.linea_id ?? 'unica'}>{f.lineas.length > 1 && <h3>{li.producto} · {cuantos([li])}</h3>}
      {lotes.map((l) => <FilaLote key={claveLote(l)} l={l} valor={b.lotes[claveLote(l)] ?? ''} poner={(v) => { setFallo(''); setB((a) => ({ ...a, lotes: { ...a.lotes, [claveLote(l)]: v } })); }} />)}{!lotes.length && <div className="hint warn">No hay lotes habilitados de {li.producto} para este documento.</div>}</div>)}
    <div className="hint" id="v22-sumL" aria-live="polite">{suma.toLocaleString('es-BO')} de {total.toLocaleString('es-BO')} {unidad}{granel ? '' : ` · ${kg(f.lineas.reduce((t, l) => t + asignado(l.linea_id) * Number(l.kg_unidad), 0))}`}{suma === total ? ' · Completo' : suma < total ? ` · Faltan ${(total - suma).toLocaleString('es-BO')}` : ` · Sobran ${(suma - total).toLocaleString('es-BO')}`}</div>
    <div className="grid"><Momento texto="Inicio de carga" valor={hora('inicio')} poner={(v) => poner('inicio', v)} /><button type="button" onClick={repartir}>{granel ? 'Distribuir cantidad' : 'Distribuir sacos'}</button></div></>;
  else if (local || s === 3) html = <>
    <div className="grid"><Momento texto="Fin de carga" valor={hora('fin')} poner={(v) => poner('fin', v)} />{sacosTotal > 0 && <Numero req texto="Sacos contados" valor={d.contados ?? ''} poner={(v) => poner('contados', v)} max={sacosTotal} />}
      <label>Estibaje<select required value={b.mixta ? 'mixta' : b.gente[0]?.modalidad ?? ''} onChange={(e) => { const v = e.target.value; setFallo(''); setB((a) => (v === 'mixta' ? { ...a, mixta: true, gente: [{ ...NADIE }, { ...NADIE }] } : { ...a, mixta: false, gente: [{ ...NADIE, modalidad: v }] })); }}><option value="">Elegir</option>{MODOS.map(([v, t]) => <option key={v} value={v}>{t}</option>)}{sacosTotal > 1 && !f.lineas.some((l) => l.presentacion === 'granel') && <option value="mixta">Mixta</option>}</select></label>
      {b.mixta && <label>Participantes<select value={String(b.gente.length)} onChange={(e) => setB((a) => ({ ...a, gente: Array.from({ length: Number(e.target.value) }, (_, i) => a.gente[i] ?? { ...NADIE }) }))}>{['2', '3', '4'].map((n) => <option key={n}>{n}</option>)}</select></label>}</div>
    {(b.mixta || b.gente[0]?.modalidad) && b.gente.map((p, i) => <div className="grid laborL" key={i}>
      {b.mixta && <label>Participante {i + 1}<select required value={p.modalidad} onChange={(e) => persona(i, { modalidad: e.target.value })}><option value="">Elegir</option>{MODOS.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>}
      {p.modalidad === 'cuadrilla' ? <label>Cuadrilla externa<select required value={p.cuadrilla_id} onChange={(e) => persona(i, { cuadrilla_id: e.target.value })}><option value="">Elegir</option>{x.cuadrillas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}</select></label>
        : <label>{p.modalidad === 'mecanizada' ? 'Equipo y operador' : 'Responsable'}<input required maxLength={80} value={p.responsable} onChange={(e) => persona(i, { responsable: e.target.value })} /></label>}
      {b.mixta && <Numero req texto="Sacos asignados" valor={p.cantidad} poner={(v) => persona(i, { cantidad: v })} max={sacosTotal} />}</div>)}
    {(b.mixta || b.gente[0]?.modalidad) && sacosTotal > 0 && <div className="hint" aria-live="polite">Distribuidos {repartidos} de {sacosTotal} · Cuadrilla externa {externos} sacos{d.extra?.trim() ? ' · Extra pendiente de revisión' : ''}</div>}
    <div className="grid">{texto('extra', 'Trabajo adicional · opcional', { req: false, max: 300 })}{texto('nota', 'Observaciones · opcional', { req: false, max: 300 })}</div>
    {!local && sacosTotal > 0 && <details className="helpL" open={num(d.rotos) > 0 || undefined}><summary>Roturas y reposiciones</summary><div className="grid"><Numero texto="Sacos rotos y repuestos" valor={d.rotos ?? ''} poner={(v) => poner('rotos', v)} max={sacosTotal} />{texto('reposicion', 'Lote de reposición', { req: false, max: 40 })}</div><small>Un cambio de lote exige corregir la asignación antes del cierre. No se descuenta otra vez.</small></details>}</>;
  else if (s === 4) html = <><div className="grid">{texto('ticket', 'Ticket de balanza', { max: 40 })}<Numero req texto="Peso bruto (kg)" valor={d.bruto ?? ''} poner={(v) => poner('bruto', v)} paso={0.001} /><Numero req texto="Tara (kg)" valor={d.tara ?? ''} poner={(v) => poner('tara', v)} paso={0.001} /></div>
    {pesoOk ? <div className="mvNumbers"><Cifra n="Nominal" v={kg(nominal)} /><Cifra n="Neto de balanza" v={kg(neto)} /><Cifra n="Diferencia" v={`${dif > 0 ? '+' : ''}${kg(dif)} · ${(100 * dif / nominal).toLocaleString('es-BO', { maximumFractionDigits: 2 })} %`} /></div> : <div className="hint">Peso nominal · {kg(nominal)}</div>}
    {fuera && (mismoPeso && f.peso?.autorizado ? <div className="hint">Diferencia autorizada · {f.peso.autorizacion}</div> : <><div className="hint warn">Diferencia fuera de tolerancia. Revise el pesaje o documente una excepción de Gerencia. Margen vigente · {kg(Number(f.peso!.margen))}{Number(f.peso!.envase) > 0 ? ` más ${kg(Number(f.peso!.envase))} de envases` : ''}.</div>
      {mismoPeso && f.autoriza_peso && <button type="button" onClick={autorizar}>Autorizar diferencia</button>}</>)}</>;
  else html = <div className="grid">{texto('precintos', 'Precintos · separar con coma', { max: 200 })}{texto('muestra', 'Código de muestra testigo', { max: 40 })}{archivo('Evidencia de cierre · opcional')}</div>;
  const marcas = [local && d.retiro === 'pie' ? 'Retiro a pie' : local ? d.placa : f.placa, local ? d.responsable : f.conductor].filter(Boolean).join(' · ');
  if (!x.carga) return <><Progreso pasos={pasos} s={f.paso} /><div className="hint">En preparación · {pasos[f.paso]}. La registran Almacén, Logística o el administrador.</div>{f.apartados.map((a, i) => <Dato key={i} n={`${a.codigo}${a.lugar ? ` · ${a.lugar}` : ''}`}>{a.cantidad}</Dato>)}{f.autoriza_peso && f.peso?.requiere && !f.peso.autorizado && <button type="button" className="main" onClick={autorizar}>Autorizar diferencia de {kg(Number(f.peso.diferencia))}</button>}</>;
  return (<>
    {(s > 0 || f.paso > 0) && <div className="row"><button type="button" onClick={liberar}>Liberar preparación</button></div>}
    <Progreso pasos={pasos} s={s} />
    <form onSubmit={seguir} noValidate>{html}
      {final && <div className="hint"><b>{marcas}</b><br />{f.apartados.map((a) => `${a.codigo} × ${Number(a.cantidad).toLocaleString('es-BO')}`).join(' · ')}{!local && <><br />Ticket {d.ticket} · Neto {kg(neto)} · {b.mixta ? 'Mixta' : MODOS.find(([v]) => v === b.gente[0]?.modalidad)?.[1]}</>}<br />Se trasladarán {kg(nominal)} de la nave al patio. Portería confirmará la salida física.</div>}
      <div ref={caja} role="alert">{fallo && <div className="hint warn">{fallo}</div>}</div><hr />
      <div className="row">{s > 0 && <button type="button" disabled={va} onClick={() => { setFallo(''); foto.current = null; setS(s - 1); }}>Anterior</button>}<small className="grow">Paso {s + 1} de {pasos.length}</small><button type="submit" className="main" disabled={va}>{va ? 'Guardando…' : final ? 'Revisar cierre' : 'Continuar'}</button></div>
    </form></>);
}
const Progreso = ({ pasos, s }: { pasos: string[]; s: number }) => <div className="progress">{pasos.map((n, i) => <span key={n} className={i === s ? 'active' : ''} aria-current={i === s ? 'step' : undefined}>{i < s ? '✓ ' : `${i + 1} · `}{n}</span>)}</div>;
function FilaLote({ l, valor, poner }: { l: LoteLibre; valor: string; poner: (v: string) => void }) {
  return <div className="lotL"><div><b>{l.codigo}</b><small>{l.lugar}{l.situacion ? ` · ${l.situacion}` : ''}</small></div><div><small>Disponibles</small><b>{Number(l.libre).toLocaleString('es-BO')}</b></div><Numero texto="A cargar" valor={valor} poner={poner} max={Number(l.libre)} /><div><small>Quedan</small><b>{(Number(l.libre) - num(valor)).toLocaleString('es-BO')}</b></div></div>;
}
