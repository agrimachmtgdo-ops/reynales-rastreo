'use client';
import Link from 'next/link';
import { useState, type ReactNode } from 'react';
import { loQueFalta, aIso, aLocal, claseDe, coincide, dia, errorToma, faltaEn, kilos, leer, limite, listoParaDictaminar, momento, NOMBRE_DICTAMEN, numero, revisarPesos, valorTexto, type Punto } from '@/lib/analisis';
import type { DatosTerminado, DetalleLote, Evidencia, FilaDictamen, Fraccion, LoteLista } from '@/lib/analisisTerminado';
import { textoFaltante, valoresParaCampos } from '@/lib/calidadOperativa';
import { mensajeFallo } from '@/lib/subir';
import Marco, { Dialogo, Titulo, useGuardar, useMarco } from './Marco';
import FormaMuestraLote from './MuestraLote';
import { Archivos, CampoToma, Etiqueta, Pie, Respaldos, subirRespaldo, useIr, useUid, type Toma } from './piezas';

type Tab = 'harina' | 'leche' | 'retenidos' | 'historial';
const TITULO: Record<Tab, string> = { harina: 'Producto terminado', leche: 'Producto terminado', retenidos: 'Retenidos y desviaciones', historial: 'Historial de dictámenes' };
const ESTADOS = ['Parcial', 'Por analizar', 'Por dictaminar', 'Por revisar', 'Retenido', 'Contramuestra', 'Liberado', 'Restringido', 'Reproceso', 'Rechazado'];
interface Props extends DatosTerminado { vista: string; q: string; corregir: string | null; puede: boolean; autoriza: boolean; tolerancia: number; usuario: string }
type Permisos = Pick<Props, 'puede' | 'autoriza' | 'tolerancia' | 'usuario' | 'nombres' | 'corregir'>;

export default function Terminado(p: Props) {
  const ir = useIr('/calidad/terminado'); const tab = p.vista as Tab; const [q, setQ] = useState(p.q), [estado, setEstado] = useState('');
  const retenido = (l: LoteLista) => l.estado === 'retenido' || l.abiertas > 0; const n = p.lotes.filter(retenido).length;
  return <Marco vista={3} valor={tab} poner={(t) => { setQ(''); setEstado(''); ir(t === 'harina' ? {} : { vista: t }); }} pestanas={[{ id: 'harina', nombre: 'Harina integral' }, { id: 'leche', nombre: 'Soya para leche' }, { id: 'retenidos', nombre: `Retenidos y desviaciones${n ? ` · ${n}` : ''}` }, { id: 'historial', nombre: 'Historial' }]}>
    <Titulo paso="CALIDAD DE PLANTA · AN-03" texto={TITULO[tab]} />
    {tab === 'historial' ? <Historial filas={p.historial ?? []} nombres={p.nombres} /> : (() => {
      const v = p.lotes.filter((l) => (tab === 'retenidos' ? retenido(l) : l.linea === tab) && (!estado || l.situacion === estado) && coincide(q, l.codigo, l.ubicacion, l.clase, l.producto));
      return <div id="an-layout"><aside><article><h2 className="row"><span className="grow">{tab === 'retenidos' ? 'En revisión' : tab === 'leche' ? 'Soya para leche' : 'Harina integral'}</span><span className="tag">{v.length}</span></h2>
        <input style={{ margin: '12px 0 7px' }} type="search" aria-label="Buscar lote" placeholder="Lote, ubicación o clase" value={q} onChange={(e) => setQ(e.target.value)} />
        <select aria-label="Estado" value={estado} onChange={(e) => setEstado(e.target.value)}><option value="">Todos los estados</option>{ESTADOS.map((x) => <option key={x}>{x}</option>)}</select>
        <div className="cards">{v.length ? v.map((l) => <button type="button" className="ticket" key={l.id} aria-current={l.id === p.detalle?.lote.id} onClick={() => ir({ vista: tab === 'retenidos' ? tab : null, lote: l.id })}><div className="row"><strong>{l.codigo}</strong><Etiqueta t={l.situacion} /></div>{kilos(l.saldo)} · {l.linea === 'leche' ? l.clase ?? 'Sin clase' : l.ubicacion ?? 'Sin ubicación'}<small>{l.situacion === 'Parcial' ? 'Fracciones independientes' : l.abiertas ? `${l.abiertas} ${l.abiertas === 1 ? 'desviación abierta' : 'desviaciones abiertas'}` : l.estado === 'retenido' ? 'Revisión de Calidad' : l.linea === 'leche' ? l.ubicacion ?? 'Sin ubicación' : dia(l.fecha)}</small></button>) : <p className="hint">Sin coincidencias.</p>}</div></article></aside>
        <div id="an-panel">{p.detalle ? <Panel key={p.detalle.lote.id} d={p.detalle} p={p} /> : <article>{p.noExiste ? 'Ese lote no existe o no es de producto terminado.' : 'Sin lotes para este filtro.'}</article>}</div></div>;
    })()}
    <details><summary>Guía y criterios de Calidad</summary>
      <p>El dictamen se da sobre todo el lote y con la evidencia de su versión vigente. Si entra producción nueva, el dictamen anterior queda en el historial y se pide una muestra que represente al conjunto.</p>
      <p>Una mezcla sin cobertura completa no se libera por porcentaje. Solo se dictamina por separado lo que está físicamente segregado y documentado con su acta.</p>
      <p>Un resultado favorable no levanta una retención: la resuelve una persona autorizada para Calidad que no produjo el lote. Ninguna decisión mueve existencias.</p></details>
  </Marco>;
}

type Abierto = 'proceso' | 'resultados' | 'medir' | 'corregir' | 'origen' | 'muestra' | 'fracciones' | 'retirar' | 'dictamen' | 'retener' | 'resolver' | null;
const Ln = ({ a, b }: { a: ReactNode; b: ReactNode }) => <div className="line"><span className="subtle">{a}</span><b>{b}</b></div>;
const externa = (d: DetalleLote) => d.f.externo && (d.presentacion === 'granel' || !d.f.origenes.length);

function Panel({ d, p }: { d: DetalleLote; p: Permisos }) {
  const { verActividad } = useMarco(); const { lote: l, f } = d; const [ab, setAb] = useState<Abierto>(p.corregir && p.corregir === d.planta?.id ? 'corregir' : null), [sel, setSel] = useState(0), [muestraF, setMuestraF] = useState<Fraccion | null>(null);
  const fr = f.fracciones[Math.min(sel, f.fracciones.length - 1)] ?? null; const cerrar = () => setAb(null); const ext = externa(d); const hereda = d.presentacion !== 'granel' && f.origenes.length > 0;
  const falta = (x: Punto) => (fr ? [] : faltaEn(f.requisitos, x)); const texto = (x: Punto) => falta(x).map((r) => loQueFalta(r.requisito)).join(' · ');
  const listo = fr ? fr.falta.length === 0 : listoParaDictaminar(f.requisitos); const motivos = fr ? [] : f.requisitos.filter((r) => !r.cumple && r.exige_motivo);
  const retenido = f.estado === 'retenido'; const situ = fr ? { por_dictaminar: 'Por revisar', liberada: 'Liberada', restringida: 'Restringida', retenida: 'Retenida' }[fr.estado] ?? 'Por revisar' : f.situacion; const hecho = fr ? fr.estado !== 'por_dictaminar' : ['liberado', 'rechazado', 'en_reproceso'].includes(f.estado) || f.situacion === 'Restringido';
  const activo = !['rechazado', 'en_reproceso'].includes(f.estado); const kgAhora = fr ? fr.kg : f.saldo_kg;
  const proc = faltaEn(f.requisitos, 'proceso');
  const checks: { n: string; ok: boolean; t: string; b: ReactNode }[] = [
    { n: 'Control en proceso', ok: proc.length === 0, t: proc.length ? proc.map((r) => loQueFalta(r.requisito)).join(' · ') : l.linea === 'harina' ? 'Extrusoras y rojo fenol · Sin desviaciones abiertas' : 'Puntos de selección · Sin desviaciones abiertas', b: <button type="button" onClick={() => setAb('proceso')}>Ver controles</button> },
    { n: 'Análisis del producto', ok: fr ? !fr.falta.some((x) => /planta|Laboratorio sin/.test(x)) : falta('producto').length === 0 && (hereda || !!d.planta || !f.planta), t: fr ? fr.falta.filter((x) => /planta|Laboratorio sin/.test(x)).join(' · ') || 'Sin observaciones' : texto('producto') || (hereda ? 'Lo respalda su lote de silo' : l.clase ? `Clase confirmada · ${l.clase}` : d.planta ? 'Muestra y resultados revisados' : 'Sin controles de planta exigidos'), b: <button type="button" disabled={!d.planta && (!p.puede || !activo)} onClick={() => setAb(d.planta ? 'resultados' : 'medir')}>{d.planta ? 'Resultados' : 'Registrar'}</button> },
    { n: 'Documentación exigida', ok: fr ? !fr.falta.some((x) => /informe/i.test(x)) : falta('documento').length === 0, t: fr ? fr.falta.filter((x) => /informe/i.test(x)).join(' · ') || 'Completa' : texto('documento') || (ext ? `${f.muestras.find((m) => m.informe?.validado_en && !m.archivada_en)?.informe?.numero ?? 'Informe'} · Validado` : 'Informe externo no exigido'), b: ext ? <Link className="bt" href={`/calidad/laboratorio?lote=${l.id}`}>Informe</Link> : <Link className="bt" href={`/calidad/fichas?producto=${l.plantilla_id}`}>Ver ficha</Link> },
    { n: 'Cobertura y trazabilidad', ok: fr ? !fr.falta.some((x) => /producción/i.test(x)) : falta('cobertura').length === 0, t: fr ? fr.falta.filter((x) => /producción/i.test(x)).join(' · ') || `${kilos(fr.kg)} separados · Acta ${fr.acta}` : texto('cobertura') || `${kilos(l.kg)} respaldados`, b: <button type="button" onClick={() => setAb('origen')}>Ver origen</button> },
  ];
  return <><article><div className="row"><h2 className="grow">{l.codigo} · {l.producto}</h2><Etiqueta t={situ} /></div><small className="k">{[f.turnos.map((t) => `${t.turno} ${dia(t.fecha)}`).slice(0, 3).join(', ') || dia(l.fecha), hereda ? `De ${f.origenes.map((o) => o.codigo).join(', ')}` : null].filter(Boolean).join(' · ')}</small>
    <div className="grid meta"><div><small>Producido</small><b>{kilos(l.kg)}</b></div><div><small>Saldo en planta</small><b>{kilos(f.saldo_kg)}</b></div><div><small>Ubicación</small><b>{l.ubicacion ?? 'Sin ubicación'}</b></div></div>
    {fr && <><div className="row split">{f.fracciones.map((x, i) => <button type="button" key={x.id} className={x.id === fr.id ? 'active' : undefined} aria-pressed={x.id === fr.id} onClick={() => setSel(i)}>{x.nombre} · {x.ubicacion} · {kilos(x.kg)}</button>)}</div><small>Separación física documentada · Acta {fr.acta} · Cada fracción conserva su propia decisión.</small></>}
    <div className="row" style={{ margin: '12px 0' }}><Link className="bt" href={`/calidad/fichas?producto=${l.plantilla_id}`}>Ver ficha</Link><button type="button" onClick={() => verActividad({ id: l.id, codigo: l.codigo })}>Actividad del lote</button>{f.estado === 'liberado' && <Link className="bt main" href={`/calidad/laboratorio?vista=certificados&lote=${l.id}`}>Certificado</Link>}</div>
    <h3>Revisión para dictamen</h3>{checks.map((c) => <div className="check" key={c.n}><span className={`dot ${c.ok ? 'tag' : 'note'}`} aria-label={c.ok ? 'Completo' : 'Pendiente'}>{c.ok ? '✓' : '!'}</span><div className="grow"><b>{c.n}</b><small>{c.t}</small></div>{c.b}</div>)}
    <div className={`strip ${hecho && /^Liberad/.test(situ) ? '' : !listo || retenido || hecho ? 'warn' : ''}`}><b>{hecho ? `${situ} · ${kilos(kgAhora)}` : retenido ? 'Retención vigente' : listo ? 'Listo para dictaminar' : 'Liberación bloqueada'}</b>
      <small>{fr?.dictamen ? fr.dictamen.motivo : hecho ? (f.situacion === 'Restringido' ? f.retencion?.motivo ?? 'Con destino restringido.' : 'Consulte la decisión en Historial.') : retenido ? `${f.retencion?.motivo ?? 'Sin motivo registrado'}${f.retencion ? ` · ${momento(f.retencion.en)}` : ''}` : fr ? (listo ? 'Dictamen propio de esta fracción. No se extiende a las demás.' : `Falta: ${fr.falta.join('; ')}.`) : listo ? (motivos.length ? `Se dictamina con fundamento por: ${motivos.map((m) => m.requisito).join('; ')}.` : 'La liberación requiere confirmación de Calidad.') : falta('cobertura').length && f.muestras.some((m) => !m.archivada_en && !m.fraccion_id) ? 'La mezcla no permite liberar una parte por porcentaje.' : 'Revise los puntos señalados.'}</small></div>
    {!p.puede ? <small>Solo consulta</small> : activo && <div className="row actions">
      {f.situacion === 'Contramuestra' && !fr && (ext ? <Link className="bt main" href={`/calidad/laboratorio?lote=${l.id}`}>Contramuestra en Laboratorio</Link> : <button type="button" className="main" onClick={() => setAb('medir')}>Registrar contramuestra</button>)}
      {retenido && !fr && <button type="button" className={f.situacion === 'Contramuestra' ? '' : 'main'} disabled={!p.autoriza} onClick={() => setAb('resolver')}>Resolver retención</button>}
      {!retenido && !hecho && !fr && <button type="button" className={listo ? 'main' : ''} onClick={() => setAb('dictamen')}>{listo ? 'Emitir dictamen' : 'Otras decisiones'}</button>}
      {fr && <>{!hecho && <button type="button" className={listo ? 'main' : ''} disabled={!p.autoriza} onClick={() => setAb('dictamen')}>{listo ? 'Emitir dictamen' : 'Ver bloqueo'}</button>}{ext && <button type="button" onClick={() => setMuestraF(fr)}>Muestra de {fr.nombre}</button>}</>}
      {!retenido && !fr && <button type="button" onClick={() => setAb('retener')}>Retener</button>}
    </div>}
    {p.puede && f.impedido && activo && f.estado !== 'liberado' && <small className="k">Usted {f.impedido}. El dictamen lo da otra persona autorizada.</small>}
  </article>
  <article><details><summary>Ficha técnica y antecedentes · {l.base}{d.ficha ? ` · ${d.ficha}` : ''}</summary><p>{d.presentacion === 'granel' ? 'Granel' : 'Envasado'} · {d.ficha ? 'La versión aplicada queda guardada en cada resultado.' : 'Sin ficha registrada en Análisis.'}</p>
    {f.aptitud.length > 0 && <><h3>Requisitos de pedidos</h3>{f.aptitud.map((x) => <Ln key={`${x.ref_id}:${x.etapa}:${x.clave}`} a={`${x.tipo} · ${x.quien}`} b={x.falta ?? `${x.nombre} · Cumple`} />)}<small>No cambian la liberación general. El lote se carga para los pedidos cuyos requisitos cumple.</small></>}
    {f.dictamenes.length ? f.dictamenes.map((x) => <Hecho key={x.id} f={{ id: x.id, loteId: l.id, codigo: l.codigo, linea: '', titulo: NOMBRE_DICTAMEN[x.decision] ?? x.decision, motivo: x.motivo, en: x.en, usuario: x.usuario, automatico: false, kg: x.kg, saldo: x.saldo_kg, version: x.version, fraccion: x.fraccion, evidencia: x.evidencia, historico: false }} nombres={p.nombres} />) : <p>Sin decisiones registradas en este módulo. Las anteriores están en Actividad del lote.</p>}</details></article>
  {ab === 'proceso' && <DialogoProceso d={d} p={p} cerrar={cerrar} />}
  {ab === 'resultados' && <DialogoResultados d={d} p={p} cerrar={cerrar} ir={setAb} />}
  {(ab === 'medir' || ab === 'corregir') && <FormaPlanta d={d} p={p} corrige={ab === 'corregir'} cerrar={cerrar} />}
  {ab === 'origen' && <DialogoOrigen d={d} p={p} cerrar={cerrar} ir={setAb} />}
  {(ab === 'muestra' || muestraF) && <FormaMuestraLote lote={{ id: l.id, codigo: l.codigo, producto: l.producto, kg: l.kg, version: f.version, etapas: d.etapas }} fraccion={muestraF ?? undefined} tolerancia={p.tolerancia} cerrar={() => { setMuestraF(null); cerrar(); }} />}
  {ab === 'fracciones' && <FormaFracciones d={d} p={p} cerrar={cerrar} />}
  {ab === 'retirar' && <FormaTexto titulo="Fin de la separación" texto="Las fracciones vuelven a ser un solo conjunto y sus muestras quedan archivadas. Se exigirá una muestra del conjunto." campo="Motivo y evidencia *" boton="Confirmar" cerrar={cerrar} enviar={(m) => ['ana_fracciones_retirar', { p_lote: l.id, p_motivo: m }, 'Separación terminada. El conjunto se evalúa otra vez.']} />}
  {(ab === 'dictamen' || ab === 'resolver' || ab === 'retener') && <FormaDictamen d={d} p={p} modo={ab} fr={ab === 'dictamen' ? fr : null} listo={listo} cerrar={cerrar} />}
  </>;
}

function Info({ titulo, cerrar, children, botones }: { titulo: string; cerrar: () => void; children: ReactNode; botones?: ReactNode }) {
  return <Dialogo titulo={titulo} cerrar={cerrar}>{children}<div className="row actions">{botones}<button type="button" className={botones ? '' : 'main'} onClick={cerrar}>Volver</button></div></Dialogo>;
}
type Envio = [Parameters<ReturnType<typeof useGuardar>>[0], Record<string, unknown>, string];
function FormaTexto({ titulo, texto, campo, boton, enviar, cerrar }: { titulo: string; texto: string; campo: string; boton: string; enviar: (m: string) => Envio; cerrar: () => void }) {
  const guardar = useGuardar(); const [m, setM] = useState(''), [error, setError] = useState(''), [va, setVa] = useState(false);
  return <Dialogo titulo={titulo} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => { e.preventDefault(); if (va) return; if (m.trim().length < 5) return setError('Escriba el motivo.'); setVa(true); const r = await guardar(...enviar(m.trim())); if (r) { setError(r); setVa(false); } else cerrar(); }}><p>{texto}</p><label>{campo}<input maxLength={280} value={m} onChange={(e) => { setError(''); setM(e.target.value); }} /></label><Pie error={error} va={va} volver={cerrar} boton={boton} /></form></Dialogo>;
}

function DialogoProceso({ d, p, cerrar }: { d: DetalleLote; p: Permisos; cerrar: () => void }) {
  const [paso, setPaso] = useState<'ver' | 'revisar' | 'vincular'>('ver'), [el, setEl] = useState<string[]>([]), [error, setError] = useState(''), [va, setVa] = useState(false); const guardar = useGuardar();
  const porRevisar = (d.f.faltantes ?? []).filter((x) => !x.revisado_en); const falta = faltaEn(d.f.requisitos, 'proceso');
  if (paso === 'revisar') return <FormaTexto titulo={`Controles omitidos · ${d.lote.codigo}`} texto="Documente qué se verificó del producto en esos intervalos. El control que faltó queda en el historial y no se da por realizado." campo="Qué se verificó y con qué respaldo *" boton="Registrar revisión" cerrar={cerrar} enviar={(m) => ['calidad_revisar_faltantes', { p_lote: d.lote.id, p_nota: m }, 'Revisión documentada. El faltante se conserva.']} />;
  if (paso === 'vincular') return <Dialogo titulo={`Vincular muestras · ${d.lote.codigo}`} cerrar={cerrar} bloqueado={va}><p>Muestras de los turnos de este lote que se tomaron antes de que tuviera código.</p>{d.sueltas.map((m) => <label key={m.id}><span><input type="checkbox" checked={el.includes(m.id)} onChange={(e) => setEl((x) => (e.target.checked ? [...x, m.id] : x.filter((y) => y !== m.id)))} /> {m.texto}</span></label>)}
    <Pie error={error} va={va} volver={cerrar} boton="Vincular a este lote" accion={async () => { if (va) return; if (!el.length) return setError('Marque al menos una muestra.'); setVa(true); const r = await guardar('calidad_vincular_muestras', { p_lote: d.lote.id, p_muestras: el }, 'Muestras vinculadas al lote.'); if (r) { setError(r); setVa(false); } else cerrar(); }} /></Dialogo>;
  return <Info titulo={`Control en proceso · ${d.lote.codigo}`} cerrar={cerrar} botones={<>{porRevisar.length > 0 && p.autoriza && <button type="button" onClick={() => setPaso('revisar')}>Revisar omitidos</button>}{d.sueltas.length > 0 && p.puede && <button type="button" onClick={() => setPaso('vincular')}>Vincular muestras</button>}<Link className="bt main" href={d.f.abiertas ? '/calidad/proceso?vista=desviaciones' : '/calidad/proceso?vista=historial'}>Abrir Control en proceso</Link></>}>
    {d.f.requisitos.filter((r) => faltaEn([{ ...r, cumple: false }], 'proceso').length).map((r) => <Ln key={r.requisito} a={r.requisito} b={r.cumple ? 'Completo' : 'Pendiente'} />)}
    {d.f.turnos.map((t) => <Ln key={t.id} a={`${dia(t.fecha)} · ${t.turno} · ${t.linea}`} b={<Link href={`/produccion/turnos/${t.id}`}>Ver turno</Link>} />)}
    {(d.f.faltantes ?? []).map((x, i) => <div key={i} className={`hint${x.revisado_en ? '' : ' warn'}`}>{x.equipo} · {dia(x.fecha)}: {textoFaltante(x)}{x.nota ? ` Revisado: ${x.nota}` : ''}</div>)}
    {d.sueltas.length > 0 && <div className="hint warn">{d.sueltas.length} {d.sueltas.length === 1 ? 'muestra de sus turnos no tiene' : 'muestras de sus turnos no tienen'} lote.</div>}
    {!falta.length && !d.f.turnos.length && <p>Sin turnos de Producción vinculados a este lote.</p>}</Info>;
}

const CLAVE: Record<string, string> = { 'C-1': 'c1', 'C-2': 'c2', 'C-3': 'c3' };
function DialogoResultados({ d, p, cerrar, ir }: { d: DetalleLote; p: Permisos; cerrar: () => void; ir: (a: Abierto) => void }) {
  const a = d.planta!; const m = d.f.mediciones.find((x) => x.analisis_id === a.id); const puede = p.puede && !['rechazado', 'en_reproceso'].includes(d.f.estado); const ev = d.f.evaluacion.filter((e) => e.momento === 'planta');
  return <Info titulo={`Análisis de planta · ${d.lote.codigo}`} cerrar={cerrar} botones={puede && <><button type="button" onClick={() => ir('corregir')}>Corregir con motivo</button>{d.f.estado !== 'liberado' && <button type="button" onClick={() => ir('medir')}>Nueva medición</button>}</>}>
    <p>{m?.referencia ?? 'Sin referencia registrada'} · {momento(a.tomada_en ?? a.fecha_muestra ?? a.creado_en)} · {a.usuario?.nombre ?? 'Sin nombre registrado'}</p>
    {ev.map((e) => <Ln key={e.parametro_id} a={<>{e.nombre}<small>{e.obligatorio || e.minimo !== null || e.maximo !== null ? limite(e) : 'Informativo'}</small></>} b={<>{valorTexto(e.valor, e.unidad)}{e.dictamen === 'evaluacion' || e.dictamen === 'rechazo' ? <> <Etiqueta t="Fuera de límite" /></> : e.dictamen === 'sin_limite' ? <> <Etiqueta t="Sin límite aprobado" /></> : null}</>} />)}
    {m?.temperatura_c != null && <Ln a="Temperatura" b={`${numero(m.temperatura_c)} °C`} />}
    {m?.pesos && <><Ln a="Composición (g)" b={`Total ${numero(m.pesos.total)} · C-1 ${numero(m.pesos.c1)} · C-2 ${numero(m.pesos.c2)} · C-3 ${numero(m.pesos.c3)} · Fuera ${numero(m.pesos.fuera)}`} /><Ln a="Clase declarada / calculada" b={`${m.clase_declarada ?? 'Sin clase'} / ${m.clase_calculada ?? '—'}`} /></>}{m?.fundamento && <div className="hint">Fundamento · {m.fundamento}</div>}
    <Respaldos rutas={a.archivos} />{d.versiones.filter((v) => v.tipo === 'planta').length > 1 && <small>Hay {d.versiones.filter((v) => v.tipo === 'planta').length} registros de planta; las versiones anteriores se conservan en Historial.</small>}
    {d.f.estado === 'liberado' && <small>Corregir un resultado retira la vigencia del dictamen y exige dictaminar otra vez.</small>}</Info>;
}

function FormaPlanta({ d, p, corrige, cerrar }: { d: DetalleLote; p: Permisos; corrige: boolean; cerrar: () => void }) {
  const uid = useUid(); const guardar = useGuardar(); const a = d.planta; const previa = a && (corrige || a.parcial) ? a : null; const m0 = previa && d.f.mediciones.find((x) => x.analisis_id === previa.id);
  const params = d.parametros.filter((x) => x.momento === 'planta'); const tallas = params.filter((x) => x.clase_tamano && CLAVE[x.clase_tamano]); const comp = tallas.length === 3; const campos = comp ? params.filter((x) => !x.clase_tamano) : params;
  const [toma, setToma] = useState<Toma>({ en: previa?.tomada_en ? aLocal(previa.tomada_en) : '', ref: m0?.referencia ?? '', tardio: '' }), [v, setV] = useState<Record<string, string>>(previa ? valoresParaCampos(previa.valores) : {});
  const [w, setW] = useState<Record<string, string>>(m0?.pesos ? valoresParaCampos(m0.pesos) : {}), [f, setF] = useState<Record<string, string>>({ temp: m0?.temperatura_c != null ? String(m0.temperatura_c).replace('.', ',') : '' }), [fotos, setFotos] = useState<File[]>([]), [error, setError] = useState(''), [va, setVa] = useState(false);
  const cal = revisarPesos(w, ['c1', 'c2', 'c3', 'fuera'], true); const cl = cal.error ? null : claseDe(cal.pct.c1!, cal.pct.c2!, cal.pct.c3!); const difiere = cl !== null && cl !== d.lote.clase;
  const pone = (k: string) => (e: { target: { value: string } }) => { setError(''); setF((x) => ({ ...x, [k]: e.target.value })); };
  const enviar = async (e: React.FormEvent) => {
    e.preventDefault(); if (va) return; const t = leer(f.temp);
    const mal = campos.find((x) => x.tipo === 'numero' && (v[x.id] ?? '').trim() && !Number.isFinite(leer(v[x.id])!)); const vacio = campos.filter((x) => x.obligatorio && !(v[x.id] ?? '').trim());
    const er = !toma.ref.trim() ? 'Identifique la muestra.' : errorToma(toma.en, toma.tardio, p.tolerancia) ?? (mal ? `El valor de «${mal.nombre}» no es un número.` : vacio.length ? `Complete: ${vacio.map((x) => x.nombre).join(', ')}.` : t !== null && !Number.isFinite(t) ? 'La temperatura no es un número.' : comp && cal.error ? cal.error : difiere && (f.fund ?? '').trim().length < 5 ? 'Justifique la diferencia de clasificación.' : !f.cubre ? 'Indique qué cubre la muestra.' : f.cubre === 'no' && (f.nota ?? '').trim().length < 5 ? 'Escriba qué parte del lote cubre.' : previa && !previa.parcial && (f.motivo ?? '').trim().length < 5 ? 'Escriba el motivo de la corrección.' : null);
    if (er) return setError(er); setVa(true);
    let archivos: string[] = []; try { if (fotos.length) archivos = await subirRespaldo(d.lote.id, 'fis', fotos); } catch (x) { setError(mensajeFallo(x, 'No se pudo subir el respaldo. Sus datos siguen en el formulario.')); return setVa(false); }
    const r = await guardar('ana_analisis_planta', { p_lote: d.lote.id, p_datos: { uid, referencia: toma.ref.trim(), tomada_en: aIso(toma.en), tardio_motivo: toma.tardio.trim() || null, valores: Object.fromEntries(campos.filter((x) => (v[x.id] ?? '').trim()).map((x) => [x.id, v[x.id]!.trim()])), temperatura_c: f.temp?.trim() || null, pesos: comp ? Object.fromEntries(['total', 'c1', 'c2', 'c3', 'fuera'].map((k) => [k, w[k]!.replace(',', '.')])) : null, fundamento: difiere ? f.fund!.trim() : null, cubre_lote: f.cubre === 'si', cobertura_nota: f.cubre === 'no' ? f.nota!.trim() : null, version_lote: d.f.version, archivos: [...(previa?.archivos ?? []), ...archivos], corrige_id: previa?.id ?? null, correccion_motivo: f.motivo?.trim() || null } }, 'Resultados registrados. La decisión sigue en manos de Calidad.');
    if (r) { setError(r); setVa(false); } else cerrar();
  };
  return <Dialogo titulo={corrige ? 'Corregir análisis de planta' : d.f.situacion === 'Contramuestra' ? `Contramuestra · ${d.lote.codigo}` : 'Análisis de planta'} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={enviar}><p>{d.lote.codigo} · {d.lote.base}{d.ficha ? ` · ${d.ficha}` : ''}</p>
    <div className="inputgrid">{campos.map((x) => x.tipo === 'numero' ? <label key={x.id}>{x.nombre}{x.unidad ? ` (${x.unidad})` : ''} · {limite(x) === 'Sin límite aprobado' ? 'Sin límite' : limite({ ...x, unidad: null })}{x.obligatorio ? ' *' : ''}<input inputMode="decimal" autoComplete="off" placeholder="Sin medir" value={v[x.id] ?? ''} onChange={(e) => { setError(''); setV((y) => ({ ...y, [x.id]: e.target.value })); }} /></label>
      : <label key={x.id}>{x.nombre}{x.obligatorio ? ' *' : ''}<select value={v[x.id] ?? ''} onChange={(e) => { setError(''); setV((y) => ({ ...y, [x.id]: e.target.value })); }}><option value="">Seleccionar</option><option value="true">Sí</option><option value="false">No</option></select></label>)}</div>
    {comp && <><h3>Composición por tamaño · gramos</h3><div className="grid">{[['total', 'Peso total'], ['c1', 'C-1'], ['c2', 'C-2'], ['c3', 'C-3'], ['fuera', 'Fuera de calibre']].map(([k, n]) => <label key={k}>{n} *<input inputMode="decimal" autoComplete="off" placeholder="Sin medir" value={w[k!] ?? ''} onChange={(e) => { setError(''); setW((y) => ({ ...y, [k!]: e.target.value })); }} /></label>)}</div>
      <div className="hint" aria-live="polite">Declarada {d.lote.clase ?? 'sin clase'} · {cl ? `Calculada ${cl} · ${(['c1', 'c2', 'c3', 'fuera'] as const).map((k, i) => `${['C-1', 'C-2', 'C-3', 'Fuera de calibre'][i]} ${numero(cal.pct[k], 2)} %`).join(' · ')}` : cal.error}</div>
      {difiere && <label>Fundamento de la discrepancia *<input maxLength={180} value={f.fund ?? ''} onChange={pone('fund')} /></label>}</>}
    {d.lote.linea === 'harina' && <label>Temperatura (°C) · Opcional<input inputMode="decimal" value={f.temp} onChange={pone('temp')} /></label>}
    <CampoToma v={toma} poner={(x) => { setError(''); setToma((y) => ({ ...y, ...x })); }} tolerancia={p.tolerancia} ocupado={va} />
    <label>Qué cubre la muestra *<select value={f.cubre ?? ''} onChange={pone('cubre')}><option value="">Seleccionar</option><option value="si">Todo el lote · {kilos(d.lote.kg)}</option><option value="no">Solo una parte</option></select></label>{f.cubre === 'no' && <label>Qué parte del lote cubre *<input maxLength={200} value={f.nota ?? ''} onChange={pone('nota')} /><output>Una muestra parcial no permite liberar el conjunto.</output></label>}
    <Archivos texto="Respaldo · Opcional" valor={fotos} poner={setFotos} ocupado={va} />{previa && !previa.parcial && <label>Motivo de la corrección *<input maxLength={300} value={f.motivo ?? ''} onChange={pone('motivo')} /><output>La versión anterior se conserva.</output></label>}
    <Pie error={error} va={va} volver={cerrar} boton="Registrar resultados" /></form></Dialogo>;
}

function DialogoOrigen({ d, p, cerrar, ir }: { d: DetalleLote; p: Permisos; cerrar: () => void; ir: (a: Abierto) => void }) {
  const { f, lote: l } = d; const ms = f.muestras.filter((m) => !m.archivada_en && m.vigente && !m.contramuestra_de); const entero = ms.some((m) => m.cubre_lote) || (!externa(d) && d.planta?.cubre_lote && d.planta.version_lote === f.version); const cubierto = entero ? l.kg : ms.filter((m) => !m.fraccion_id).reduce((s, m) => s + Number(m.kg), 0); const resto = l.kg - cubierto; const ok = !faltaEn(f.requisitos, 'cobertura').length;
  const sep = p.autoriza && ['en_analisis', 'en_produccion', 'retenido'].includes(f.estado) && f.saldo_kg > 0;
  return <Info titulo={`Origen y cobertura · ${l.codigo}`} cerrar={cerrar} botones={<>{p.puede && externa(d) && !f.fracciones.length && !['rechazado', 'en_reproceso'].includes(f.estado) && <button type="button" onClick={() => ir('muestra')}>Vincular nueva muestra</button>}{sep && (f.fracciones.length ? <button type="button" onClick={() => ir('retirar')}>Terminar separación</button> : <button type="button" onClick={() => ir('fracciones')}>Documentar fracciones</button>)}</>}>
    {f.fracciones.map((x) => <Ln key={x.id} a={`${x.nombre} · ${x.ubicacion} · ${f.muestras.find((m) => m.fraccion_id === x.id && !m.archivada_en)?.codigo ?? 'Sin respaldo'}`} b={kilos(x.kg)} />)}{f.fracciones[0] && <><p>Acta {f.fracciones[0].acta} · Fracciones independientes. La muestra de una no cubre las demás.</p><Respaldos rutas={f.fracciones[0].archivos} /></>}
    {f.turnos.map((t) => <Ln key={t.id} a={`${dia(t.fecha)} · ${t.turno} · ${t.linea}`} b={t.silos.length ? `Silo ${t.silos.join(', ')}` : '—'} />)}
    {f.origenes.map((o) => <Ln key={o.id} a={`Lote de silo · ${o.codigo}`} b={<Link href={`/calidad/terminado?lote=${o.id}`}>Abrir</Link>} />)}
    {d.origen.filter((o) => !f.origenes.some((x) => x.id === o.id)).map((o) => <Ln key={o.id} a={`${o.producto} · ${o.codigo}${o.ticket ? ` · Ticket ${o.ticket}` : ''}`} b={<>{kilos(o.kg)}{['retenido', 'rechazado'].includes(o.estado) && <> <Etiqueta t={o.estado === 'retenido' ? 'Retenido' : 'Rechazado'} /></>}</>} />)}
    {!d.origen.length && !f.origenes.length && <p className="k">Sin consumo de materia prima vinculado por Producción.</p>}
    {ms.filter((m) => !m.fraccion_id).map((m) => <Ln key={m.id} a={`Muestra ${m.codigo} · ${m.cubre_lote ? 'Todo el conjunto' : m.cobertura_nota ?? 'Parcial'}`} b={kilos(m.kg)} />)}
    {resto > 0 && !f.fracciones.length && <Ln a="Sin respaldo" b={kilos(resto)} />}
    <Ln a="Producción total" b={kilos(l.kg)} />{d.salidas !== null && <Ln a="Salida registrada" b={kilos(d.salidas)} />}<Ln a="Saldo actual" b={kilos(f.saldo_kg)} />
    <p className="hint">{ok ? 'Muestra representativa vinculada a la versión vigente.' : f.fracciones.length ? 'Revise la fracción seleccionada.' : 'Cobertura incompleta. No se admite liberación proporcional.'}</p></Info>;
}

function FormaFracciones({ d, p, cerrar }: { d: DetalleLote; p: Permisos; cerrar: () => void }) {
  const guardar = useGuardar(); const [f, setF] = useState(() => [1, 2].map(() => ({ uid: crypto.randomUUID() as string, kg: '', ubicacion: '' }))), [g, setG] = useState({ acta: '', motivo: '' }), [arch, setArch] = useState<File[]>([]), [error, setError] = useState(''), [va, setVa] = useState(false);
  const suma = Math.round(f.reduce((s, x) => s + (leer(x.kg) || 0), 0) * 10) / 10; const cambia = (i: number, c: Partial<(typeof f)[number]>) => { setError(''); setF((x) => x.map((y, j) => (i === j ? { ...y, ...c } : y))); }; void p;
  return <Dialogo titulo={`Fracciones segregadas · ${d.lote.codigo}`} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => {
    e.preventDefault(); if (va) return; if (f.some((x) => !((leer(x.kg) ?? 0) > 0) || x.ubicacion.trim().length < 2)) return setError('Complete los kilos y la ubicación de cada fracción.'); if (suma !== Number(d.f.saldo_kg)) return setError(`Las fracciones deben sumar el saldo en planta: van ${kilos(suma)} de ${kilos(d.f.saldo_kg)}.`); if (g.acta.trim().length < 2 || g.motivo.trim().length < 5) return setError('Escriba el acta y el motivo.'); if (!arch.length) return setError('Adjunte el acta de la segregación física.');
    setVa(true); let rutas: string[]; try { rutas = await subirRespaldo(d.lote.id, 'acta', arch); } catch (x) { setError(mensajeFallo(x, 'No se pudo subir el acta.')); return setVa(false); }
    const r = await guardar('ana_fracciones_registrar', { p_lote: d.lote.id, p_datos: { version_lote: d.f.version, acta: g.acta.trim(), motivo: g.motivo.trim(), archivos: rutas, fracciones: f.map((x) => ({ uid: x.uid, kg: leer(x.kg), ubicacion: x.ubicacion.trim() })) } }, 'Fracciones documentadas. Cada una lleva su muestra y su dictamen.'); if (r) { setError(r); setVa(false); } else cerrar();
  }}><p>Solo para producto que ya está físicamente separado. No mueve existencias.</p>{f.map((x, i) => <div className="grid two" key={x.uid}><label>Fracción {String.fromCharCode(65 + i)} · kg *<input inputMode="decimal" value={x.kg} onChange={(e) => cambia(i, { kg: e.target.value })} /></label><label>Ubicación *<input maxLength={80} value={x.ubicacion} onChange={(e) => cambia(i, { ubicacion: e.target.value })} /></label></div>)}
    <div className="row" style={{ margin: '10px 0' }}><small className="grow">{kilos(suma)} de {kilos(d.f.saldo_kg)}</small>{f.length < 8 && <button type="button" onClick={() => setF((x) => [...x, { uid: crypto.randomUUID(), kg: '', ubicacion: '' }])}>Otra fracción</button>}{f.length > 2 && <button type="button" onClick={() => setF((x) => x.slice(0, -1))}>Quitar última</button>}</div>
    <div className="grid two"><label>Acta de segregación *<input maxLength={60} value={g.acta} onChange={(e) => setG({ ...g, acta: e.target.value })} /></label><label>Motivo *<input maxLength={280} value={g.motivo} onChange={(e) => setG({ ...g, motivo: e.target.value })} /></label></div><Archivos texto="Acta y fotos *" valor={arch} poner={setArch} ocupado={va} /><Pie error={error} va={va} volver={cerrar} boton="Documentar fracciones" /></form></Dialogo>;
}

function FormaDictamen({ d, p, modo, fr, listo, cerrar }: { d: DetalleLote; p: Permisos; modo: 'dictamen' | 'resolver' | 'retener'; fr: Fraccion | null; listo: boolean; cerrar: () => void }) {
  const uid = useUid(); const guardar = useGuardar(); const [f, setF] = useState<Record<string, string>>({ dec: modo === 'retener' ? 'retenido' : '', ubi: d.lote.ubicacion ?? '' }), [ok, setOk] = useState(false), [arch, setArch] = useState<File[]>([]), [error, setError] = useState(''), [va, setVa] = useState(false);
  if (fr && !listo) return <Info titulo={`Fracción ${fr.nombre} bloqueada`} cerrar={cerrar}><p>{kilos(fr.kg)} en {fr.ubicacion} siguen sin dictamen: {fr.falta.join('; ')}. La muestra de otra fracción no la cubre.</p></Info>;
  const ops: [string, string][] = modo === 'resolver' ? [['evaluacion', 'Volver a evaluación'], ['contramuestra', 'Solicitar contramuestra'], ['reproceso', 'Reproceso'], ['rechazado', 'Rechazado']] : fr ? [['liberado', 'Liberado'], ['restringido', 'Restringido'], ['retenido', 'Retenido']] : [...(listo ? [['liberado', 'Liberado'], ['restringido', 'Restringido']] as [string, string][] : []), ['contramuestra', 'Contramuestra'], ['reproceso', 'Reproceso'], ['rechazado', 'Rechazado']];
  const nc = f.dec === 'reproceso' || f.dec === 'rechazado'; const pide = !fr && f.dec === 'liberado' ? d.f.requisitos.filter((r) => !r.cumple && r.exige_motivo) : [];
  const enviar = async (e: React.FormEvent) => {
    e.preventDefault(); if (va) return; const m = (f.why ?? '').trim();
    const er = !f.dec ? 'Elija la decisión.' : m.length < 5 ? 'Indique el fundamento.' : f.dec === 'restringido' && m.length < 8 ? 'Detalle el destino autorizado.' : nc && m.length < 10 ? 'Escriba el fundamento con detalle.' : nc && f.ubi!.trim().length < 2 ? 'Escriba dónde está físicamente el producto.' : nc && !arch.length ? 'Adjunte al menos una foto o documento.' : modo !== 'retener' && !ok ? 'Confirme el alcance de su decisión.' : null;
    if (er) return setError(er); setVa(true); let rutas: string[] = []; try { if (arch.length) rutas = await subirRespaldo(d.lote.id, 'dic', arch); } catch (x) { setError(mensajeFallo(x, 'No se pudo subir el respaldo.')); return setVa(false); }
    const r = fr ? await guardar('ana_fraccion_dictaminar', { p_fraccion: fr.id, p_datos: { uid, decision: f.dec, motivo: m, evidencia: d.f.huella } }, `Dictamen de la fracción ${fr.nombre} registrado. Saldo sin cambios.`) : await guardar('ana_dictaminar', { p_lote: d.lote.id, p_datos: { uid, decision: f.dec, motivo: m, version_lote: d.f.version, estado: d.f.estado, evidencia: d.f.huella, ubicacion: nc ? f.ubi!.trim() : null, archivos: rutas } }, modo === 'resolver' ? 'Resolución registrada. Sin liberación automática.' : modo === 'retener' ? 'Lote retenido.' : 'Dictamen registrado. Saldo sin cambios.');
    if (r) { setError(r); setVa(false); } else cerrar();
  };
  return <Dialogo titulo={modo === 'retener' ? `Retener ${d.lote.codigo}` : modo === 'resolver' ? 'Resolver retención' : 'Dictamen de Calidad'} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={enviar}>
    <p>{d.lote.codigo}{fr ? ` · ${fr.nombre} · ${fr.ubicacion}` : ''} · {kilos(fr ? fr.kg : d.f.saldo_kg)}{d.ficha ? ` · Ficha ${d.ficha}` : ''}</p>{modo === 'resolver' && d.f.retencion && <div className="hint warn">{d.f.retencion.motivo ?? 'Sin motivo registrado'} · {momento(d.f.retencion.en)} · {d.f.retencion.automatico ? 'Automático' : (d.f.retencion.usuario && p.nombres[d.f.retencion.usuario]) || 'Sin nombre registrado'}</div>}
    {modo !== 'retener' && <label>Decisión *<select value={f.dec} onChange={(e) => { setError(''); setF({ ...f, dec: e.target.value }); }}><option value="">Seleccionar</option>{ops.filter(([k]) => p.autoriza || ['liberado', 'reproceso', 'rechazado'].includes(k)).map(([k, n]) => <option key={k} value={k}>{n}</option>)}</select></label>}
    {pide.length > 0 && <div className="hint warn">Su fundamento debe responder por: {pide.map((r) => r.requisito).join('; ')}.</div>}
    <label>{modo === 'dictamen' ? 'Fundamento y destino autorizado, si aplica *' : 'Motivo y evidencia *'}<input maxLength={220} value={f.why ?? ''} onChange={(e) => { setError(''); setF({ ...f, why: e.target.value }); }} /></label>
    {nc && <><label>Dónde está el producto *<input maxLength={80} value={f.ubi} onChange={(e) => setF({ ...f, ubi: e.target.value })} /></label><Archivos texto="Foto o documento *" valor={arch} poner={setArch} ocupado={va} /></>}
    {modo !== 'retener' && <label><span><input type="checkbox" checked={ok} onChange={(e) => { setError(''); setOk(e.target.checked); }} /> Confirmo el alcance de mi decisión</span></label>}
    <small>{f.dec === 'restringido' ? 'El lote queda detenido y sale únicamente con su excepción autorizada.' : modo === 'resolver' ? 'Volver a evaluación no libera el lote.' : 'El dictamen no mueve existencias. Reproceso solicita intervención de Producción.'}</small>
    <Pie error={error} va={va} volver={cerrar} boton={modo === 'retener' ? 'Confirmar retención' : modo === 'resolver' ? 'Confirmar resolución' : 'Confirmar dictamen'} /></form></Dialogo>;
}

const Foto = ({ e }: { e: Evidencia }) => <>{e.resultados.length ? e.resultados.map((r, i) => <Ln key={i} a={`${r.nombre}${r.etapa ? ` · ${r.etapa}` : ''}`} b={valorTexto(r.valor, r.unidad)} />) : 'Sin resultados registrados.'}{e.informes.length > 0 && <Ln a="Informe" b={e.informes.join(', ')} />}{e.pendientes.length > 0 && <p>Pendiente en ese momento: {e.pendientes.join('; ')}.</p>}</>;
function Hecho({ f, nombres }: { f: FilaDictamen; nombres: Record<string, string> }) {
  return <div className="history"><div className="row"><b className="grow">{f.codigo}{f.fraccion ? ` / ${f.fraccion}` : ''} · {f.titulo}</b>{f.kg !== null && kilos(f.kg)}</div>{f.motivo}<small>{[momento(f.en), f.automatico ? 'Automático' : f.historico ? null : (f.usuario && nombres[f.usuario]) || 'Sin nombre registrado', f.evidencia?.ficha ? `Ficha ${f.evidencia.ficha}` : null, f.saldo !== null ? `Saldo del lote ${kilos(f.saldo)}` : null].filter(Boolean).join(' · ')}</small>
    {f.evidencia ? <details><summary>Resultados de esta versión</summary><Foto e={f.evidencia} /></details> : <div className="row" style={{ marginTop: 6 }}><Link className="bt" href={`/calidad/historial?lote=${f.loteId}`}>Ver expediente</Link></div>}</div>;
}
function Historial({ filas, nombres }: { filas: FilaDictamen[]; nombres: Record<string, string> }) {
  const [q, setQ] = useState(''), [h, setH] = useState(false); const v = filas.filter((f) => (!h || f.historico) && coincide(q, f.codigo, f.titulo, f.motivo));
  return <article><div className="row"><input type="search" className="grow" value={q} aria-label="Buscar en el historial" placeholder="Buscar lote, decisión o motivo" onChange={(e) => setQ(e.target.value)} /><button type="button" aria-pressed={h} className={h ? 'active' : undefined} onClick={() => setH(true)}>Pendientes históricos</button><button type="button" onClick={() => { setQ(''); setH(false); }}>Todos</button></div>
    {v.length ? v.slice(0, 200).map((f) => <Hecho key={f.id} f={f} nombres={nombres} />) : <p>Sin registros para la búsqueda.</p>}{v.length > 200 && <p>Se muestran 200 de {v.length}. Use la búsqueda.</p>}</article>;
}
