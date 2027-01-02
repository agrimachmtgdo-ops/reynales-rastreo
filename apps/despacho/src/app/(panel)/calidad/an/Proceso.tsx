'use client';
import Link from 'next/link';
import { useEffect, useState, type FormEvent } from 'react';
import { aIso, aLocal, coincide, dia, errorToma, leer, momento, numero, revisarPesos } from '@/lib/analisis';
import type { Caso, DatosProceso, Marcha, Muestra } from '@/lib/analisisProceso';
import { situacionEquipo, type EquipoProceso, type TurnoProceso } from '@/lib/calidadOperativa';
import Marco, { Dialogo, Titulo, useGuardar, useMarco } from './Marco';
import { CampoToma, Pie, useIr, useUid, type Toma } from './piezas';

type Tab = 'harina' | 'leche' | 'desviaciones' | 'historial';
const LINEA = { harina: 'Harina integral', leche: 'Soya para leche' } as const;
/** Puntos de selección de la soya para leche. */
const PUNTOS = [{ id: 'Alimentación', o: 'Entrada del grano' }, { id: 'Producto seleccionado', o: 'Salida de selección' }, { id: 'Rechazo electrónico', o: 'Descarte de la seleccionadora' }];
const hora = (iso: string | null | undefined) => (iso ? momento(iso).slice(13) : '—');
const dur = (m: number) => `${Math.floor(m / 60)} h ${Math.round(m % 60)} min`;
type Abrir = { tipo: 'muestra'; turno: string; equipo?: { id: string; nombre: string }; punto?: string; caso?: Caso; corrige?: Muestra } | { tipo: 'resolver' | 'accion'; caso: Caso } | null;
interface Props { datos: DatosProceso | null; vista: string; desviacion: string | null; turno: string | null; equipo: string | null; corregir: string | null; puede: boolean; autoriza: boolean; tolerancia: number; funcion: string }

export default function Proceso({ datos, ...p }: Props) {
  const ir = useIr('/calidad/proceso');
  const pedido = datos?.turnos.find((t) => t.id === p.turno); const corr = datos?.muestras.find((m) => m.id === p.corregir && !m.corregida) ?? null;
  const tab: Tab = p.desviacion ? 'desviaciones' : corr ? corr.linea : pedido ? (pedido.linea === 'leche' ? 'leche' : 'harina') : (['harina', 'leche', 'desviaciones', 'historial'] as Tab[]).find((x) => x === p.vista) ?? 'harina';
  const [d, setD] = useState<Abrir>(corr?.turnoId ? { tipo: 'muestra', turno: corr.turnoId, equipo: corr.equipoId ? { id: corr.equipoId, nombre: corr.equipo } : undefined, punto: corr.linea === 'leche' ? corr.equipo : undefined, corrige: corr } : null);
  const [ahora, setAhora] = useState(datos?.ahora ?? 0);
  useEffect(() => { const i = setInterval(() => setAhora(Date.now()), 30_000); return () => clearInterval(i); }, []);
  const abiertas = datos?.casos.filter((c) => !c.cerrada) ?? []; const omitidos = datos ? faltantes(datos) : []; const n = abiertas.length + omitidos.length;
  return <Marco vista={2} valor={tab} poner={(t) => ir(t === 'harina' ? {} : { vista: t })} pestanas={[{ id: 'harina', nombre: LINEA.harina }, { id: 'leche', nombre: LINEA.leche }, { id: 'desviaciones', nombre: <>Desviaciones{n > 0 && <> <span className="note">{n}</span></>}</> }, { id: 'historial', nombre: 'Historial' }]}>
    <Titulo paso="CALIDAD DE PLANTA · AN-02" texto={tab === 'desviaciones' ? 'Desviaciones' : tab === 'historial' ? 'Historial' : 'Control en proceso'}>{ahora > 0 && <b suppressHydrationWarning>{hora(new Date(ahora).toISOString())}</b>}</Titulo>
    {!datos ? <article><h2>Sin acceso a Planta</h2><p>Su perfil no consulta los turnos de Producción.</p></article>
      : tab === 'harina' || tab === 'leche' ? <VistaLinea key={tab} linea={tab} datos={datos} ahora={ahora} n={abiertas.filter((c) => c.linea === tab).length + omitidos.filter((o) => o.linea === tab).length} puede={p.puede} abrir={setD} ir={ir} elegido={p.turno} />
      : tab === 'desviaciones' ? <Desviaciones casos={datos.casos} omitidos={omitidos} puede={p.puede} autoriza={p.autoriza} abrir={setD} elegida={p.desviacion} />
      : <Historial datos={datos} puede={p.puede} abrir={setD} linea={p.vista} />}
    <details><summary>Guía y criterios de control</summary>
      <p>El rojo fenol se controla en cada extrusora según su propia marcha declarada, sin contar paradas. Otra extrusora no adelanta ni detiene su plazo. Los horómetros siguen en prueba y no se usan.</p>
      <p>Sin arranque declarado no se puede comprobar el plazo: el control queda como incierto, no como cumplido. Una muestra registrada con más de {p.tolerancia} minutos pide el motivo.</p>
      <p>Cerrar el turno conserva los pendientes. Resolver una desviación no libera el lote: el dictamen corresponde a Producto terminado.</p></details>
    {d?.tipo === 'muestra' && datos && <FormaMuestra key={`${d.turno}${d.equipo?.id ?? d.punto}`} a={d} datos={datos} tolerancia={p.tolerancia} funcion={p.funcion} puede={p.puede} cerrar={() => { setD(null); if (p.corregir) ir({ vista: tab }); }} />}
    {d?.tipo === 'resolver' && <FormaResolver c={d.caso} cerrar={() => setD(null)} />}
    {d?.tipo === 'accion' && <FormaAccion c={d.caso} cerrar={() => setD(null)} />}
  </Marco>;
}

interface Omitido { clave: string; linea: 'harina'; titulo: string; detalle: string; turnoId: string; lotes: { id: string; codigo: string }[] }
/** Controles que la marcha declarada exigía y no están, o extrusoras sin arranque: pendientes que el cierre no borra. */
const faltantes = (d: DatosProceso): Omitido[] => d.turnos.filter((t) => t.linea !== 'leche').flatMap((t) => t.equipos.filter((e) => !e.sin_trabajo && ((e.omitidos ?? 0) > 0 || (!e.arranque && t.estado !== 'abierto'))).map((e): Omitido => ({
  clave: `${t.id}${e.id}`, linea: 'harina', titulo: `${e.nombre} · ${e.arranque ? 'Control vencido' : 'Marcha sin declarar'}`, detalle: `${dia(t.fecha)} · ${t.turno} · ${e.arranque ? `${e.omitidos} ${e.omitidos === 1 ? 'control omitido' : 'controles omitidos'} según la marcha declarada` : 'No se puede comprobar cada cuánto se controló'}`, turnoId: t.id, lotes: t.lotes })));

function VistaLinea({ linea, datos, ahora, n, puede, abrir, ir, elegido }: { linea: 'harina' | 'leche'; datos: DatosProceso; ahora: number; n: number; puede: boolean; abrir: (a: Abrir) => void; ir: ReturnType<typeof useIr>; elegido: string | null }) {
  const turnos = datos.turnos.filter((t) => (t.linea === 'leche') === (linea === 'leche')); const t = turnos.find((x) => x.id === elegido) ?? turnos[0] ?? null;
  const ult = datos.muestras.filter((m) => m.linea === linea && !m.corregida).slice(0, 3);
  return <>
    {!t ? <article><h2>Sin turnos en curso ni recientes</h2><p>Los controles aparecen cuando Producción abre el turno.</p><Link className="bt" href="/produccion/turnos">Ir a Turnos</Link></article> : <>
      <div className="row bar"><div className="grow"><b>{LINEA[linea]} · {t.turno}{t.estado === 'abierto' ? '' : ` · ${dia(t.fecha)}`}</b><small>Desde las {hora(t.desde)}{t.estado === 'abierto' && ahora ? ` · ${dur(Math.max(0, Math.floor((Math.min(ahora, Date.parse(t.hasta)) - Date.parse(t.desde)) / 60_000)))} de turno` : ''} · Marcha declarada</small></div>
        {turnos.length > 1 && <select aria-label="Turno" value={t.id} onChange={(e) => ir({ turno: e.target.value })}>{turnos.map((x) => <option key={x.id} value={x.id}>{dia(x.fecha)} · {x.turno}{x.estado === 'abierto' ? ' · en curso' : ''}</option>)}</select>}
        {t.estado === 'abierto' ? <Link className="bt" href={`/produccion/turnos/${t.id}`}>Ver turno</Link> : <span className="tag quiet">Cerrado</span>}</div>
      {n > 0 && <div className="hint warn row"><b className="grow">{n} {n === 1 ? 'pendiente' : 'pendientes'} de Calidad · Liberación bloqueada para el producto afectado</b><button type="button" onClick={() => ir({ vista: 'desviaciones' })}>Revisar</button></div>}
      <div className={linea === 'leche' ? 'trio' : 'duo'}>{linea === 'harina' ? t.equipos.map((e) => <TarjetaExtrusora key={e.id} t={t} e={e} m={datos.marcha.find((x) => x.turno_id === t.id && x.equipo_id === e.id)} ahora={ahora} puede={puede || !!t.registra_rojo} abrir={abrir} />)
        : PUNTOS.map((x) => <TarjetaPunto key={x.id} t={t} punto={x} frecuencia={datos.frecuencia} ult={datos.muestras.find((m) => m.linea === 'leche' && m.turnoId === t.id && m.equipo.startsWith(x.id) && !m.corregida)} ahora={ahora} puede={puede} abrir={abrir} />)}</div>
      {linea === 'harina' && t.equipos.length === 0 && <article><p>El turno no tiene extrusoras activas.</p></article>}</>}
    <article><div className="row"><h2 className="grow">Últimas muestras</h2><button type="button" onClick={() => ir({ vista: 'historial' })}>Ver historial</button></div>{ult.length ? ult.map((m) => <FilaMuestra key={m.id} m={m} />) : <p>Sin muestras.</p>}</article></>;
}
const Ln = ({ a, b }: { a: string; b: string }) => <div className="line"><span className="subtle">{a}</span><b>{b}</b></div>;
const nombreLotes = (t: TurnoProceso) => t.lotes.map((l) => l.codigo).join(', ') || 'Todavía sin lote';

function TarjetaExtrusora({ t, e, m, ahora, puede, abrir }: { t: TurnoProceso; e: EquipoProceso; m?: Marcha; ahora: number; puede: boolean; abrir: (a: Abrir) => void }) {
  const s = situacionEquipo(e, t, ahora); const cerrado = t.estado !== 'abierto'; const resta = s.minutos === null ? null : t.intervalo - s.minutos;
  const parada = e.parado && e.cuenta_desde ? t.intervalo - Math.max(0, Math.floor((Date.parse(m?.hasta ?? new Date(ahora).toISOString()) - Date.parse(e.cuenta_desde)) / 60_000)) : null;
  const estado = cerrado ? 'Cerrado' : e.sin_trabajo ? 'No trabajó' : !e.arranque ? 'Sin declarar' : e.parado ? 'En pausa' : 'En marcha'; const vencido = s.tipo === 'atrasado';
  const proximo = cerrado ? 'Cerrado' : e.sin_trabajo ? '—' : s.tipo === 'sin_horario' ? 'Sin verificar' : e.parado ? (parada !== null ? `${Math.max(0, parada)} min` : '—') : vencido || resta! <= 0 ? 'Ahora' : hora(new Date(ahora + resta! * 60_000).toISOString());
  const pct = s.minutos === null ? (parada !== null ? (100 * (t.intervalo - parada)) / t.intervalo : 0) : (100 * s.minutos) / t.intervalo;
  return <article><div className="row"><h2 className="grow">{e.nombre}</h2><span className={estado === 'En marcha' ? 'tag' : cerrado || e.sin_trabajo ? 'tag light' : 'note'}>{estado}</span></div><small className="k">{nombreLotes(t)}{m?.silo ? ` · Silo ${m.silo}` : ''}</small>
    <div className={`strip${vencido ? ' bad' : !cerrado && (s.tipo === 'sin_horario' || e.parado || (resta !== null && resta <= 15)) ? ' warn' : ''}`}><div className="row"><div className="grow">{cerrado ? 'Turno' : vencido ? 'Control vencido' : s.tipo === 'sin_horario' ? 'Arranque sin declarar' : e.parado ? 'Tiempo restante' : 'Próximo control'}</div><b className="metric" suppressHydrationWarning>{proximo}</b></div><div className="track"><i style={{ width: `${Math.max(0, Math.min(100, pct))}%` }} /></div><div className="k" style={{ fontSize: 13 }}>Rojo fenol · cada {t.intervalo} min efectivos</div></div>
    <div className="push"><Ln a="Marcha efectiva" b={m?.minutos == null ? 'Sin dato' : dur(m.minutos)} /><Ln a="Última muestra" b={e.ultima ? hora(e.ultima) : 'Pendiente'} /><Ln a="Resultado" b={e.resultado ? { adecuado: 'Adecuado', crudo: 'Crudo' }[e.resultado] ?? 'Observado' : '—'} />{e.resultado && !e.arranque && <Ln a="Situación" b="Por revisar: sin marcha declarada" />}</div>
    <div className="row actions"><button type="button" className="main" disabled={!puede} onClick={() => abrir({ tipo: 'muestra', turno: t.id, equipo: { id: e.id, nombre: e.nombre } })}>{cerrado ? 'Análisis posterior' : 'Registrar muestra'}</button></div>
    <details><summary>Marcha declarada y cambios</summary><small>Origen · Producción</small>{m?.tramos.length ? m.tramos.map((x, i) => <Ln key={i} a={`${hora(x.desde)} – ${i === m.tramos.length - 1 && !cerrado && !e.parado ? 'en curso' : hora(x.hasta)}`} b={dur((Date.parse(x.hasta) - Date.parse(x.desde)) / 60_000)} />) : <p>Producción todavía no declaró el arranque: el plazo no se puede comprobar.</p>}
      {!!m?.sin_hora && <p>Hay {m.sin_hora} min de paradas anotadas sin hora, que no se descontaron.</p>}{!!e.omitidos && <p>{e.omitidos} {e.omitidos === 1 ? 'control omitido' : 'controles omitidos'} según esta marcha.</p>}
      <div className="row" style={{ marginBottom: 10 }}><Link className="bt" href={`/produccion/turnos/${t.id}`}>Abrir el turno</Link></div><small>Los eventos de marcha los declara el jefe de turno.</small></details></article>;
}
function TarjetaPunto({ t, punto, frecuencia, ult, ahora, puede, abrir }: { t: TurnoProceso; punto: { id: string; o: string }; frecuencia: number | null; ult?: Muestra; ahora: number; puede: boolean; abrir: (a: Abrir) => void }) {
  const cerrado = t.estado !== 'abierto'; const min = ult ? Math.floor((ahora - Date.parse(ult.en)) / 60_000) : null; const resta = frecuencia && min !== null ? frecuencia - min : null; const vencido = resta !== null && resta < 0 && !cerrado;
  return <article><div className="row"><h2 className="grow">{punto.id}</h2><span className={cerrado ? 'tag light' : 'tag'}>{cerrado ? 'Cerrado' : 'En turno'}</span></div><small className="k">{nombreLotes(t)} · {punto.o}</small>
    <div className={`strip${vencido ? ' bad' : !cerrado && !ult ? ' warn' : ''}`}><div className="row"><div className="grow">{cerrado ? 'Turno' : vencido ? 'Control vencido' : !ult ? 'Muestra requerida' : 'Próximo control'}</div><b className="metric" suppressHydrationWarning>{cerrado ? 'Cerrado' : !ult ? 'Al estabilizar' : resta === null ? 'Sin plazo' : resta <= 0 ? 'Ahora' : hora(new Date(ahora + resta * 60_000).toISOString())}</b></div><div className="track"><i style={{ width: `${resta === null || !frecuencia ? 0 : Math.max(0, Math.min(100, 100 * (1 - resta / frecuencia)))}%` }} /></div><div className="k" style={{ fontSize: 13 }}>Selección · {frecuencia ? `cada ${frecuencia} min` : 'frecuencia sin aprobar en la ficha'}</div></div>
    <div className="push"><Ln a="Última muestra" b={ult ? (ult.toma ? hora(ult.en) : 'Hora sin registrar') : 'Pendiente'} /><Ln a="Resultado" b={ult?.resultado ?? '—'} /></div>
    <div className="row actions"><button type="button" className="main" disabled={!puede} onClick={() => abrir({ tipo: 'muestra', turno: t.id, punto: punto.id })}>{cerrado ? 'Análisis posterior' : 'Registrar muestra'}</button></div>
    <details><summary>Marcha declarada y cambios</summary><small>Origen · Producción</small><p>La marcha y las paradas de la línea se declaran en el turno.</p><div className="row" style={{ marginBottom: 10 }}><Link className="bt" href={`/produccion/turnos/${t.id}`}>Abrir el turno</Link></div></details></article>;
}
function FilaMuestra({ m, accion }: { m: Muestra; accion?: () => void }) {
  return <details><summary className="entry"><span><b>{m.equipo}</b><small>{m.lote ?? 'Sin lote todavía'}</small></span><span>{m.toma ? hora(m.en) : 'Hora de toma sin registrar'}<small>{m.toma && dia(m.en) === dia(m.registrada) ? `${dia(m.en)} · Registro ${hora(m.registrada)}` : m.toma ? `${dia(m.en)} · Registro ${momento(m.registrada)}` : `Registro ${momento(m.registrada)}`}</small></span><span>{m.contra ? 'Contramuestra' : m.corrige ? 'Muestra corregida' : 'Muestra'}{m.corregida && <small>Sustituida por una corrección</small>}</span><span>{m.resultado} ›</span></summary>
    <div className="hint">Registró {m.quien} · {m.linea === 'harina' ? 'Rojo fenol' : 'Selección'}<br />{m.detalle.join(' · ')}{m.contra && <><br />Vinculada a la desviación D-{m.contra.slice(0, 4).toUpperCase()}</>}</div>
    <div className="row" style={{ marginBottom: 12 }}>{m.loteId && <Link className="bt" href={`/calidad/terminado?lote=${m.loteId}`}>Ver lote</Link>}{accion && !m.corregida && <button type="button" onClick={accion}>Corregir con motivo</button>}</div></details>;
}

function Desviaciones({ casos, omitidos, puede, autoriza, abrir, elegida }: { casos: Caso[]; omitidos: Omitido[]; puede: boolean; autoriza: boolean; abrir: (a: Abrir) => void; elegida: string | null }) {
  const orden = [...casos].sort((a, b) => Number(b.id === elegida) - Number(a.id === elegida) || Number(!!a.cerrada) - Number(!!b.cerrada));
  return <><p>Calidad revisa cada intervalo afectado, incluso después del cierre operativo.</p>
    {!casos.length && !omitidos.length && <article><h2>Sin desviaciones abiertas</h2><p>Las muestras observadas y los controles omitidos aparecen aquí hasta que Calidad los resuelve.</p></article>}
    {orden.map((c) => <article key={c.id}><div className="row"><h2 className="grow">{c.clave} · {c.equipo} · {c.titulo}</h2><span className={c.cerrada ? 'tag' : 'tag bad'}>{c.cerrada ? 'Resuelta' : 'Liberación bloqueada'}</span></div>
      <p>{c.lote ?? 'Sin lote todavía'} · {c.toma ? `Desde ${momento(c.desde)}` : 'Hora de toma sin registrar'} · Registrada {momento(c.abierta)}</p>
      {c.acciones.map((a, i) => <div className="hint" key={i}>Acción · {a}</div>)}{c.contras.map((x, i) => <p key={i}>Contramuestra · {momento(x.en)} · {x.resultado}</p>)}
      {c.cerrada ? <p>{c.cerrada}</p> : <><div className="row">{!c.acciones.length && puede && <button type="button" onClick={() => abrir({ tipo: 'accion', caso: c })}>Anotar acción</button>}<button type="button" disabled={!puede || !c.turnoId} onClick={() => abrir({ tipo: 'muestra', turno: c.turnoId!, equipo: c.equipoId ? { id: c.equipoId, nombre: c.equipo } : undefined, punto: c.punto ?? undefined, caso: c })}>Contramuestra</button><button type="button" className="main" disabled={!autoriza} onClick={() => abrir({ tipo: 'resolver', caso: c })}>Resolver en Calidad</button>{c.loteId && <Link className="bt" href={`/calidad/terminado?lote=${c.loteId}`}>Ver lote</Link>}</div>
        <small className="k">Resuelve una persona autorizada para Calidad que no haya tomado la muestra. Una muestra posterior no sustituye el control omitido.</small></>}</article>)}
    {omitidos.map((o) => <article key={o.clave}><div className="row"><h2 className="grow">{o.titulo}</h2><span className="tag bad">Liberación bloqueada</span></div><p>{o.detalle}</p><div className="row"><Link className="bt" href={`/produccion/turnos/${o.turnoId}`}>Abrir el turno</Link>{o.lotes.map((l) => <Link className="bt main" key={l.id} href={`/calidad/terminado?lote=${l.id}`}>Revisar en {l.codigo}</Link>)}</div><small className="k">Calidad documenta qué verificó en la ficha del lote. El faltante queda en el historial.</small></article>)}</>;
}

function Historial({ datos, puede, abrir }: { datos: DatosProceso; puede: boolean; abrir: (a: Abrir) => void; linea: string }) {
  const [linea, setLinea] = useState(''), [q, setQ] = useState(''); const vivos = new Set(datos.turnos.map((t) => t.id));
  const v = datos.muestras.filter((m) => (!linea || m.linea === linea) && coincide(q, m.equipo, m.lote, m.resultado, m.quien, ...m.detalle));
  return <article><div className="grid two"><label>Línea<select value={linea} onChange={(e) => setLinea(e.target.value)}><option value="">Ambas líneas</option><option value="harina">{LINEA.harina}</option><option value="leche">{LINEA.leche}</option></select></label><label>Buscar<input type="search" value={q} placeholder="Equipo, lote, resultado o responsable" onChange={(e) => setQ(e.target.value)} /></label></div>
    <p className="k">Últimas {datos.muestras.length} muestras · Hora de la muestra y hora de registro</p>
    {v.length ? v.map((m) => <FilaMuestra key={m.id} m={m} accion={puede && m.turnoId && vivos.has(m.turnoId) ? () => abrir({ tipo: 'muestra', turno: m.turnoId!, equipo: m.equipoId ? { id: m.equipoId, nombre: m.equipo } : undefined, punto: m.linea === 'leche' ? m.equipo : undefined, corrige: m }) : undefined} />) : 'Sin coincidencias.'}</article>;
}

const esMasa = (p: { nombre: string; unidad: string | null }) => p.unidad === '%' && !/humedad|prote|aceite|grasa/i.test(p.nombre);
function FormaMuestra({ a, datos, tolerancia, funcion, puede, cerrar }: { a: Extract<Abrir, { tipo: 'muestra' }>; datos: DatosProceso; tolerancia: number; funcion: string; puede: boolean; cerrar: () => void }) {
  const uid = useUid(); const guardar = useGuardar(); const { avisar } = useMarco(); const c = a.corrige; const soya = !a.equipo; const t = datos.turnos.find((x) => x.id === a.turno); const cerrado = !!t && t.estado !== 'abierto';
  const [toma, setToma] = useState<Toma>({ en: c?.toma ? aLocal(c.en) : '', ref: '', tardio: '' }), [f, setF] = useState<Record<string, string>>({ resultado: c?.crudo?.resultado ?? '', temp: c?.crudo?.temperatura_c?.toString().replace('.', ',') ?? '', hum: c?.crudo?.humedad_pct?.toString().replace('.', ',') ?? '', nota: c?.crudo?.nota ?? '', lote: a.caso?.loteId ?? c?.loteId ?? (t?.lotes.length === 1 ? t.lotes[0]!.id : ''), clase: 'C-1' });
  const [pesos, setPesos] = useState<Record<string, string>>({}), [error, setError] = useState(''), [va, setVa] = useState(false);
  const pone = (k: string) => (e: { target: { value: string } }) => { setError(''); setF((x) => ({ ...x, [k]: e.target.value })); };
  const [prod, setProd] = useState(() => datos.productos.find((x) => x.parametros.some((y) => a.caso?.medir.some((m) => m.id === y.id) || c?.crudo?.valores?.[y.id] !== undefined))?.id ?? datos.productos[0]?.id ?? '');
  const params = datos.productos.find((x) => x.id === prod)?.parametros ?? []; const masa = params.filter((x) => esMasa(x)); const otros = params.filter((x) => !esMasa(x));
  const claves = masa.filter((x) => (pesos[x.id] ?? '').trim()).map((x) => x.id); const cal = revisarPesos(pesos, claves, false); const observado = f.resultado !== '' && f.resultado !== (soya ? 'conforme' : 'adecuado');
  const clasifica = soya && a.punto === 'Producto seleccionado' && !a.caso && !c; const nombre = a.equipo?.nombre ?? a.punto ?? '';
  const enviar = async (e: FormEvent) => {
    e.preventDefault(); if (va) return;
    const m = errorToma(toma.en, toma.tardio, tolerancia, t?.desde); if (m) return setError(m);
    if (a.caso && Date.parse(aIso(toma.en)) <= Date.parse(a.caso.desde)) return setError('La contramuestra se toma después de la muestra observada.');
    for (const [k, n] of [['temp', 'La temperatura'], ['hum', 'La humedad']] as const) { const v = leer(f[k]); if (v !== null && (!Number.isFinite(v) || (k === 'hum' && v > 100))) return setError(`${n} no es válida.`); }
    if (soya) { if (!claves.length && !otros.some((x) => (pesos[x.id] ?? '').trim())) return setError('Registre al menos una medición. Use 0 solo si lo comprobó.'); if (claves.length && cal.error) return setError(cal.error); }
    if (!f.resultado) return setError('Seleccione el resultado.'); if (observado && puede && (f.act ?? '').trim().length < 5) return setError('Indique la acción correctiva realizada.');
    if (c && (f.motivo ?? '').trim().length < 5) return setError('Escriba el motivo de la corrección.');
    setVa(true); setError('');
    const r = await guardar('ana_proceso_registrar', { p_datos: { uid, tipo: soya ? 'seleccion' : 'rojo_fenol', turno_id: a.turno, equipo_id: a.equipo?.id ?? null, lote_id: f.lote || null, tomada_en: aIso(toma.en), tardio_motivo: toma.tardio.trim() || null, nota: f.nota?.trim() || null, desviacion_id: a.caso?.id ?? null, corrige_id: c?.id ?? null, correccion_motivo: c ? f.motivo!.trim() : null, accion: observado ? f.act?.trim() || null : null, avisado_a: f.avisa?.trim() || null,
      ...(soya ? { producto_id: prod, punto: clasifica ? `${a.punto} · ${f.clase}` : a.punto, evaluacion: f.resultado, valores: Object.fromEntries(otros.filter((x) => (pesos[x.id] ?? '').trim()).map((x) => [x.id, pesos[x.id]!.trim()])), ...(claves.length ? { pesos: { total: pesos.total!.replace(',', '.'), ...Object.fromEntries(claves.map((k) => [k, pesos[k]!.replace(',', '.')])) } } : {}) } : { resultado: f.resultado, temperatura_c: leer(f.temp), humedad_pct: leer(f.hum), fotos: [] }) } },
      observado ? 'Desviación abierta. Revise el producto afectado.' : a.caso ? 'Contramuestra guardada. La retención continúa hasta la resolución.' : cerrado ? 'Análisis posterior guardado. No borra el control que faltó.' : `Muestra guardada · ${nombre}`);
    if (r) { setError(r); setVa(false); } else { cerrar(); if (observado) avisar('Desviación abierta. Revise el producto afectado.'); }
  };
  const campo = (x: (typeof params)[number], u: string) => <label key={x.id}>{x.nombre} ({u})<input inputMode="decimal" autoComplete="off" placeholder="Sin medir" value={pesos[x.id] ?? ''} onChange={(e) => { setError(''); setPesos((p) => ({ ...p, [x.id]: e.target.value })); }} />{c?.crudo?.valores?.[x.id] !== undefined && <output>Antes: {numero(c.crudo.valores[x.id])} {x.unidad}</output>}</label>;
  return <Dialogo titulo={`${c ? 'Corregir muestra' : a.caso ? 'Contramuestra' : cerrado ? 'Análisis posterior' : 'Nueva muestra'} · ${nombre}`} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={enviar}>
    <p>{t ? `${dia(t.fecha)} · ${t.turno}` : 'Turno anterior'} · {funcion}</p>
    {a.caso && <div className="hint warn">Vinculada a {a.caso.clave} · {a.caso.titulo}. La retención continúa hasta la resolución.{a.caso.medir.length > 0 && ` Vuelva a medir ${a.caso.medir.map((m) => m.nombre).join(', ')}.`}</div>}
    {cerrado && !a.caso && <div className="hint">El turno ya cerró: la muestra queda como posterior y el control omitido sigue pendiente de revisión.</div>}
    <CampoToma v={toma} poner={(x) => { setError(''); setToma((y) => ({ ...y, ...x })); }} tolerancia={tolerancia} sinRef ocupado={va} />
    {!a.caso && !c && t && t.lotes.length > 1 && <label>Lote<select value={f.lote} onChange={pone('lote')}><option value="">Todavía sin lote</option>{t.lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo}</option>)}</select></label>}
    {soya ? <>{datos.productos.length > 1 && !a.caso && !c && <label>Ficha del producto<select value={prod} onChange={(e) => setProd(e.target.value)}>{datos.productos.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select></label>}
      <div className="grid two">{clasifica && <label>Clasificación<select value={f.clase} onChange={pone('clase')}><option>C-1</option><option>C-2</option><option>C-3</option></select></label>}<label>Peso de muestra (g)<input inputMode="decimal" autoComplete="off" placeholder="Sin medir" value={pesos.total ?? ''} onChange={(e) => { setError(''); setPesos((p) => ({ ...p, total: e.target.value })); }} /></label>{otros.map((x) => campo(x, x.unidad ?? ''))}</div>
      <div className="grid">{masa.map((x) => campo(x, 'g'))}</div>
      <div className="hint" aria-live="polite">{cal.total > 0 ? [...claves.map((k) => `${masa.find((x) => x.id === k)!.nombre} ${numero(cal.pct[k], 2)} %`), `Resto ${numero(Math.round((cal.total - cal.suma) * 1000) / 1000)} g`].join(' · ') : 'Ingrese el peso para calcular los porcentajes.'}</div></>
      : <details open={!!(f.temp || f.hum) || undefined}><summary>Mediciones técnicas opcionales</summary><small>Solo si se midieron. Sin límites técnicos aprobados.</small><div className="grid two"><label>Salida (°C)<input inputMode="decimal" placeholder="Sin medir" value={f.temp} onChange={pone('temp')} /></label><label>Humedad (%)<input inputMode="decimal" placeholder="Sin medir" value={f.hum} onChange={pone('hum')} /></label></div></details>}
    <label>{soya ? 'Evaluación del responsable *' : 'Rojo fenol *'}<select value={f.resultado} onChange={pone('resultado')}><option value="">Seleccione resultado</option>{soya ? <><option value="conforme">Sin observaciones</option><option value="desviado">Observado</option></> : <><option value="adecuado">Adecuado</option><option value="crudo">Crudo</option><option value="revisar">Otro resultado observado</option></>}</select></label>
    {observado && puede && <><label>Acción correctiva realizada *<input maxLength={200} value={f.act ?? ''} onChange={pone('act')} /></label><label>A quién se avisó<input maxLength={80} value={f.avisa ?? ''} placeholder="Opcional" onChange={pone('avisa')} /></label></>}
    {c && <label>Motivo de la corrección *<input maxLength={300} value={f.motivo ?? ''} onChange={pone('motivo')} /><output>La versión anterior se conserva.</output></label>}
    <label>Observaciones<input maxLength={180} value={f.nota} placeholder="Opcional" onChange={pone('nota')} /></label>
    <Pie error={error} va={va} volver={cerrar} boton="Guardar muestra" /></form></Dialogo>;
}
function FormaResolver({ c, cerrar }: { c: Caso; cerrar: () => void }) {
  const guardar = useGuardar(); const [f, setF] = useState({ alcance: '', decision: 'retenida', motivo: '' }), [error, setError] = useState(''), [va, setVa] = useState(false);
  return <Dialogo titulo={`Resolver ${c.clave} · ${c.equipo}`} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => {
    e.preventDefault(); if (va) return; if (f.alcance.trim().length < 3 || f.motivo.trim().length < 5) return setError('Identifique el alcance y el respaldo.');
    if (f.decision === 'corregida' && !c.contras.some((x) => x.bien)) return setError('Se requiere una contramuestra favorable.');
    setVa(true); const r = await guardar('calidad_cerrar_desviacion', { p_id: c.id, p_resolucion: f.decision, p_motivo: `${f.alcance.trim()} · ${f.motivo.trim()}`.slice(0, 300) }, f.decision === 'retenida' ? 'Se mantiene la retención.' : 'Revisión documentada. Sin liberación automática.'); if (r) { setError(r); setVa(false); } else cerrar();
  }}><p>{c.lote ?? 'Sin lote todavía'} · {c.titulo} · Desde {momento(c.desde)}</p>
    <label>Producto e intervalo revisados *<input maxLength={120} value={f.alcance} onChange={(e) => setF({ ...f, alcance: e.target.value })} /></label>
    <label>Decisión<select value={f.decision} onChange={(e) => setF({ ...f, decision: e.target.value })}><option value="retenida">Mantener retenido</option><option value="corregida">Concluir revisión documental</option><option value="descartada">Descartar con fundamento</option></select></label>
    <label>Fundamento y evidencia *<input maxLength={170} value={f.motivo} onChange={(e) => setF({ ...f, motivo: e.target.value })} /></label>
    <p className="hint">Concluir la revisión no libera el lote. El dictamen corresponde a Producto terminado.</p><Pie error={error} va={va} volver={cerrar} boton="Registrar resolución" /></form></Dialogo>;
}
function FormaAccion({ c, cerrar }: { c: Caso; cerrar: () => void }) {
  const guardar = useGuardar(); const [f, setF] = useState({ a: '', q: '', s: '' }), [error, setError] = useState(''), [va, setVa] = useState(false);
  return <Dialogo titulo={`Acción · ${c.clave}`} cerrar={cerrar} bloqueado={va}><form noValidate onSubmit={async (e) => { e.preventDefault(); if (va) return; if (f.q.trim().length < 2 || f.a.trim().length < 5 || f.s.trim().length < 5) return setError('Complete la acción, a quién se avisó y su evidencia.'); setVa(true); const r = await guardar('calidad_seguir_desviacion', { p_id: c.id, p_datos: { avisado_a: f.q.trim(), accion: f.a.trim(), evidencias: [], sin_evidencia: f.s.trim() } }, 'Acción registrada.'); if (r) { setError(r); setVa(false); } else cerrar(); }}>
    <label>Acción correctiva realizada *<input maxLength={300} value={f.a} onChange={(e) => setF({ ...f, a: e.target.value })} /></label><label>A quién se avisó *<input maxLength={80} value={f.q} onChange={(e) => setF({ ...f, q: e.target.value })} /></label><label>Evidencia o motivo de no tenerla *<input maxLength={200} value={f.s} onChange={(e) => setF({ ...f, s: e.target.value })} /></label>
    <Pie error={error} va={va} volver={cerrar} boton="Guardar acción" /></form></Dialogo>;
}
