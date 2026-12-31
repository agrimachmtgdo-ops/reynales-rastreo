'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useMemo, useState, type FormEvent, type ReactNode } from 'react';
import { envases, kg, type DocumentoPendiente, type PendientesAlmacen } from '@/lib/almacenes';
import { METODO_CORTO, llano, nombreEnvase, renglones, type Panorama, type Renglon } from '@/lib/almacenesV22';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { llamar } from '../v22/accion';
import { Titulo, nuevoUid, useMarco } from '../v22/Marco';
import { Cifra, Dato, Momento, Numero, Pestanas, aIso, ahoraBo, refOperacion } from '../v22/piezas';

const TAREAS = ['transferencias', 'devoluciones', 'reenvasado', 'salidas', 'historial', 'recibir'] as const;
type Tarea = (typeof TAREAS)[number];
export interface Sector { id: string; nave: string; sector: string }
interface Medida { unidades?: number; completos?: number; kg: number; presentacion?: string; parciales?: number[]; metodo?: string }
export interface Revision { id: string; documento_id: string; documento: string; producto: string; producto_id: string; lote: string | null; lote_id: string | null; revision: number; estado: 'en_revision' | 'devuelta' | 'corregida' | 'recibida'; declarado: Medida; recibido: Medida; motivo: string;
  registrado_en: string; por: string | null; devolvio: string | null; devuelto_por: string | null; devuelto_en: string | null; folio: string | null; correccion: string | null; corregido_id: string | null; corrigio: string | null; corregido_en: string | null; viva: boolean }
export interface SalidaEspecial { id: string; lote_id: string; codigo: string; producto: string; presentacion: string; tipo: string; destinatario: string; unidades: number | null; kg: number; estado: 'pedida' | 'autorizada'; referencia: string | null; motivo: string; pidio: string | null; pidio_id: string | null; autorizo: string | null }
export interface VistaOperaciones { sin_cantidad: { id: string; silo: string; terminado_en: string }[]; declarados: Record<string, number[]>; revisiones: Revision[]; salidas: SalidaEspecial[]; corrige: boolean; autoriza: boolean; yo: string }
type Lugar = { nave: string; sector: string } | null;
export interface OperacionHecha { id: string; tipo: string; documento_tipo: string; documento_id: string | null; documento: string; metodo: string; estado: string; esperado_unidades: number | null; esperado_kg: number; recibido_unidades: number | null; recibido_kg: number; completos: number | null; parciales: number[];
  detalle: Record<string, unknown>; ocurrido_en: string; registrado_en: string; observacion: string | null; motivo_anulacion: string | null; destino_tipo: string; posicion: string | null; entregado_por: string | null; recibido_por: string | null;
  producto: { id: string; nombre: string } | null; lote: { codigo: string; presentacion: string } | null; origen: Lugar; sector: Lugar; silo: { codigo: string } | null }
interface Datos { p: Panorama; pendientes: PendientesAlmacen; v: VistaOperaciones; sectores: Sector[]; hechas: OperacionHecha[]; firmas: Record<string, string>; registra: boolean; jefe: boolean; anulaTodo: boolean }

const nombre = (s: Lugar | undefined) => (s ? `${s.nave} · ${s.sector}` : '');
const n0 = (t: string) => (t.trim() === '' ? 0 : Number(t));
const r2 = (n: number) => Math.round(n * 100) / 100;
const NADA = 'Sin cambios hasta confirmar';

export default function Operaciones({ inicial, busca, error, p, pendientes, v, ...r }: { inicial: string; busca: string; error: string | null; p: Panorama | null; pendientes: PendientesAlmacen | null; v: VistaOperaciones | null } & Omit<Datos, 'p' | 'pendientes' | 'v'>) {
  const [tarea, setTarea] = useState<Tarea>(TAREAS.find((t) => t === inicial) ?? 'transferencias'), { avisar } = useMarco();
  const ir = (t: string, mensaje = '') => { setTarea(t as Tarea); avisar(mensaje); window.scrollTo(0, 0); try { history.replaceState(null, '', `/almacen/movimientos?op=${t}`); } catch { /* la dirección es solo comodidad */ } };
  const porRecibir = pendientes?.documentos.filter((d) => d.clase === 'embodegamiento').length ?? 0, abiertas = v?.revisiones.filter((x) => x.estado === 'en_revision' || x.estado === 'devuelta').length ?? 0;
  const d = p && pendientes && v ? { p, pendientes, v, ...r } : null;
  return (<>
    <Titulo texto="Operaciones internas">{tarea !== 'recibir' && <button type="button" className="taskI" onClick={() => ir('recibir')}>Recibir de Producción · {porRecibir + (v?.revisiones.filter((x) => (x.estado === 'en_revision' || x.estado === 'devuelta') && !x.viva).length ?? 0)}{abiertas ? ` · ${abiertas} por conciliar` : ''}</button>}</Titulo>
    <div id="v22-panel">
      <Pestanas etiqueta="Operación" valor={tarea} poner={(t) => ir(t)} opciones={[{ id: 'transferencias', nombre: 'Transferencias' }, { id: 'devoluciones', nombre: 'Devoluciones' }, { id: 'reenvasado', nombre: 'Reenvasado' }, { id: 'salidas', nombre: 'Salidas especiales' }, { id: 'historial', nombre: 'Historial' }]} />
      {error && <div className="fallo" role="alert">{error}</div>}
      {d && (tarea === 'historial' ? <Historial d={d} busca={busca} /> : !d.registra && tarea !== 'recibir' ? <article><h2>Consulta</h2><p>Su perfil consulta las operaciones. Las registran Almacén, Producción y Logística.</p><button type="button" onClick={() => ir('historial')}>Abrir historial</button></article>
        : !d.p.con_sectores ? <article><h2>Sin naves ni sectores registrados</h2><p>Las operaciones empiezan con el primer sector. Lo registra Producción o Gerencia en «Naves y sectores».</p><div className="row"><Link className="bt" href="/almacen/sectores">Naves y sectores</Link><button type="button" onClick={() => ir('historial')}>Abrir historial</button></div></article>
          : tarea === 'transferencias' ? <Transferir d={d} ir={ir} /> : tarea === 'recibir' ? <Recibir d={d} ir={ir} /> : tarea === 'devoluciones' ? <Devoluciones d={d} ir={ir} /> : tarea === 'reenvasado' ? <Reenvasar d={d} ir={ir} /> : <Salidas d={d} ir={ir} />)}
    </div>
  </>);
}
type Ir = (t: string, mensaje?: string) => void;

/** Envía una vez: el mismo envío repetido conserva su identidad y no duplica el registro. */
function useEnvio(ir: Ir) {
  const { preguntar } = useMarco(), router = useRouter(), [uid] = useState(nuevoUid);
  return (titulo: string, cuerpo: ReactNode, boton: string, fn: Parameters<typeof llamar>[0], args: (uid: string) => Record<string, unknown>, hecho: string) => preguntar({ titulo, cuerpo, boton, alAceptar: async () => {
    const x = await llamar(fn, args(uid));
    if (!x.ok) return x.mensaje;
    router.refresh(); ir('historial', hecho);
  } });
}
const SinDocumentos = ({ ir, children }: { ir: Ir; children: ReactNode }) => <article><h2>Sin operaciones disponibles</h2><p>{children}</p><button type="button" onClick={() => ir('historial')}>Abrir historial</button></article>;
function Pie({ listo, texto = 'Revisar operación' }: { listo: boolean; texto?: string }) { return <div className="row"><small className="grow">{NADA}</small><button className="main" id="v22-mvSave" type="submit" disabled={!listo}>{texto}</button></div>; }
const Resumen = ({ lote, ruta, nota, efecto, pie }: { lote: string; ruta: string; nota: ReactNode; efecto: string; pie: string }) => <><p>{lote}</p><p>{ruta}</p><div className="hint">{nota}</div><p>{efecto}</p><small>{pie}</small></>;
const reglaHora = (h: string) => (!h || h > ahoraBo() ? 'Use una fecha y hora que no sea futura.' : null);

// ─── Transferencias ───────────────────────────────────────────────────────────────────────────────────────────────
function Transferir({ d, ir }: { d: Datos; ir: Ir }) {
  const enviar = useEnvio(ir), todas = useMemo(() => renglones(d.p).dentro, [d.p]), filas = todas.filter((x) => x.tipo !== 'silo' && x.tipo !== 'directa' && x.kg > 0.05);
  const productos = [...new Map(filas.map((x) => [x.grupo, x.producto])).entries()].sort((a, b) => filas.filter((x) => x.grupo === b[0]).length - filas.filter((x) => x.grupo === a[0]).length || a[1].localeCompare(b[1], 'es'));
  const [prod, setProd] = useState(productos[0]?.[0] ?? ''), suyos = filas.filter((x) => x.grupo === prod), primero = (g: string) => { const a = filas.filter((x) => x.grupo === g); return (a.find((x) => x.situacion === 'libre' && x.parciales.length) ?? a.find((x) => x.situacion === 'libre') ?? a[0])?.clave ?? ''; };
  const [clave, setClave] = useState(() => primero(productos[0]?.[0] ?? '')), x = suyos.find((y) => y.clave === clave);
  const [destino, setDestino] = useState(''), [cant, setCant] = useState('0'), [parc, setParc] = useState<string[]>([]), [hora, setHora] = useState(ahoraBo), [obs, setObs] = useState('');
  const elegir = (c: string) => { setClave(c); setDestino(''); setCant('0'); setParc([]); };
  if (!x) return <SinDocumentos ir={ir}>No hay producto en naves para trasladar.</SinDocumentos>;
  const registra = x.situacion === 'sin_ubicar', granel = x.presentacion === 'granel', destinos = d.sectores.filter((s) => s.id !== x.sector_id), dest = destino || destinos[0]?.id || '';
  const traba = x.situacion === 'conteo' ? 'Ubicación en conteo. Elija otro origen o destino.' : x.situacion === 'por_contar' ? 'Kilos y unidades incompatibles. Solicite un recuento.' : null;
  const n = registra ? x.completos ?? 0 : n0(cant), kp = x.parciales.filter((y) => registra || parc.includes(y.id)).reduce((t, y) => t + Number(y.kg), 0), np = registra ? x.parciales.length : parc.length;
  const q = registra ? x.kg : granel ? n0(cant) : r2(n * (x.kgUnidad ?? 0) + kp), libres = x.situacion === 'libre' ? x.libres : (x.completos ?? 0) - x.apartadoU;
  const enDestino = filas.filter((y) => y.lote_id === x.lote_id && y.sector_id === dest).reduce((t, y) => t + y.kg, 0), total = r2(todas.filter((y) => y.grupo === prod).reduce((t, y) => t + y.kg, 0));
  const mal = traba ? null : reglaHora(hora) ?? (d.p.conteo?.sectores.includes(dest) ? 'Ubicación en conteo. Elija otro origen o destino.' : q === 0 ? null : !granel && (!Number.isInteger(n) || n < 0) ? 'Indique unidades enteras.'
    : q < 0 || q > x.kg + 0.05 || (!granel && n > (x.completos ?? 0)) ? 'Revise la cantidad. Debe ser positiva y estar disponible en ese origen.' : !granel && !registra && x.apartadoU > 0 && n > (x.completos ?? 0) - x.apartadoU ? `Hay sacos apartados para una carga. Disponibles para transferir · ${libres}` : null);
  const listo = !traba && !mal && q > 0 && !!dest, antes = (a: number, b: number) => `${kg(a)} → ${kg(b)}`, lugarD = nombre(d.sectores.find((s) => s.id === dest));
  const nota = `${granel ? '' : `${n} ${n === 1 ? 'completo' : 'completos'}${np ? ` + ${np} ${np === 1 ? 'parcial' : 'parciales'}` : ''} · `}${kg(q)}`, efecto = registra ? 'Solo cambia la ubicación asignada.' : 'Se registran salida y entrada con la misma referencia.';
  function mandar(e: FormEvent) {
    e.preventDefault(); if (!listo || !x) return;
    enviar(registra ? 'Confirmar ubicación' : 'Transferencia', <Resumen lote={`${x.producto} · ${x.codigo}`} ruta={`${x.lugar} → ${lugarD}`} nota={nota} efecto={efecto} pie={fechaHoraBo(aIso(hora))} />, 'Confirmar', 'alm_transferir', (uid) => ({ p_datos: {
      uid, lote_id: x.lote_id, origen_sector_id: x.sector_id ?? '', sector_id: dest, completos: granel ? undefined : n, parciales: registra ? x.parciales.map((y) => y.id) : parc, kg: granel ? q : undefined, ocurrido_en: aIso(hora), observacion: obs.trim() } }),
    registra ? 'Ubicación confirmada.' : 'Transferencia registrada. El total del producto no cambió.');
  }
  return (<>
    {d.pendientes.origenes.length > 0 && <Origenes d={d} filas={filas} />}
    <article className="mvCard"><form id="v22-mvForm" onSubmit={mandar} noValidate>
      <div className="grid">
        <label>Producto<select value={prod} onChange={(e) => { setProd(e.target.value); elegir(primero(e.target.value)); }}>{productos.map(([id, t]) => <option key={id} value={id}>{t}</option>)}</select></label>
        <label>Lote y origen<select id="v22-mvSrc" value={clave} onChange={(e) => elegir(e.target.value)}>{suyos.map((y) => <option key={y.clave} value={y.clave}>{y.codigo} · {y.lugar} · {kg(y.kg)}{y.situacion === 'restringido' ? ' · Restringido' : ''}</option>)}</select></label>
      </div>
      <div className={`hint${traba ? ' warn' : ''}`}>{traba ?? (registra ? <><b>Confirmar ubicación</b> · Identifique dónde se encuentra el lote. No se registra un traslado físico.</> : <>Saldo de origen · {kg(x.kg)} · {x.detalle}</>)}</div>
      {!traba && <>
        <div className="grid"><label>{registra ? 'Sector verificado' : 'Destino'}<select value={dest} onChange={(e) => setDestino(e.target.value)}>{destinos.map((s) => <option key={s.id} value={s.id}>{nombre(s)}</option>)}</select></label>
          {!registra && <Numero texto={granel ? 'Kilogramos' : 'Envases completos'} valor={cant} poner={setCant} paso={granel ? 0.1 : 1} />}</div>
        {!registra && x.parciales.map((y, i) => <label className="mvCheck" key={y.id}><input type="checkbox" checked={parc.includes(y.id)} onChange={(e) => setParc(e.target.checked ? [...parc, y.id] : parc.filter((z) => z !== y.id))} />Incluir parcial {i + 1} · {kg(y.kg)}</label>)}
      </>}
      <div className="grid mvExtra"><Momento valor={hora} poner={setHora} /><label>Observación · opcional<input maxLength={240} value={obs} placeholder="Motivo o respaldo" onChange={(e) => setObs(e.target.value)} /></label></div>
      <div id="v22-mvPreview" aria-live="polite">{mal ? <p className="hint warn">{mal}</p> : traba ? null : q === 0 || !listo ? <div className="mvNumbers"><Cifra n={`Origen · ${x.codigo}`} v={kg(x.kg)} /><Cifra n={`Destino · ${x.codigo}`} v={kg(enDestino)} /><Cifra n="Total del producto" v={kg(total)} /></div>
        : <div className="hint"><b>{registra ? 'Confirmar ubicación' : 'Transferencia'}</b><div className="mvNumbers"><Cifra n={registra ? 'Sin sector · antes → después' : 'Origen · antes → después'} v={antes(x.kg, r2(x.kg - q))} /><Cifra n="Destino · antes → después" v={antes(enDestino, r2(enDestino + q))} /><Cifra n="Total del producto" v={kg(total)} /></div>{nota}<br /><small>{efecto}</small></div>}</div>
      <Pie listo={listo} />
    </form></article></>);
}

/** Una carga o un consumo de un lote repartido en varios lugares: falta decir de cuál salió. */
function Origenes({ d, filas }: { d: Datos; filas: Renglon[] }) {
  const { preguntar, avisar } = useMarco(), router = useRouter(), o = d.pendientes.origenes, [uid, setUid] = useState(nuevoUid);
  return (<details className="prodNote"><summary>{o.length === 1 ? '1 salida sin sector de origen' : `${o.length} salidas sin sector de origen`} · Ver pendiente</summary>{o.map((x) => (
    <div className="line" key={x.movimiento_id}><div>{x.documento}<br /><small>{x.producto} · {x.codigo} · {x.unidades == null ? kg(x.kg) : `${envases(x.presentacion, x.unidades)}, ${kg(x.kg)}`}</small></div><button type="button" onClick={() => preguntar({ titulo: 'Confirmar el sector de origen', boton: 'Confirmar',
      cuerpo: <><p>{x.documento} · {x.codigo}. La salida ya se descontó del libro.</p><label>Sector de origen<select name="sector" required>{filas.filter((y) => y.lote_id === x.lote_id && y.sector_id).map((y) => <option key={y.clave} value={y.sector_id!}>{y.lugar} · {kg(y.kg)}</option>)}</select></label></>,
      alAceptar: async (f) => { const r = await llamar('alm_confirmar_origen', { p_datos: { uid, movimiento_id: x.movimiento_id, origen_sector_id: String(f.get('sector') ?? '') } }); if (!r.ok) return r.mensaje; setUid(nuevoUid()); avisar('Origen confirmado.'); router.refresh(); } })}>Confirmar origen</button></div>))}</details>);
}

// ─── Recibir de Producción ────────────────────────────────────────────────────────────────────────────────────────
function Recibir({ d, ir }: { d: Datos; ir: Ir }) {
  const docs = d.pendientes.documentos.filter((x) => x.clase === 'embodegamiento'), [id, setId] = useState(docs[0]?.documento_id ?? ''), doc = docs.find((x) => x.documento_id === id) ?? docs[0], sc = d.v.sin_cantidad;
  const abierta = (x: Revision) => x.estado === 'en_revision' || x.estado === 'devuelta', deDoc = doc && d.v.revisiones.find((x) => x.documento_id === doc.documento_id && abierta(x)), sueltas = d.v.revisiones.filter((x) => abierta(x) && !x.viva);
  const [otra, setOtra] = useState(false);
  return (<>
    {sc.length > 0 && <details className="prodNote"><summary>{sc.length === 1 ? '1 envasado sin cantidad' : `${sc.length} envasados sin cantidad`} en Producción · Ver pendiente</summary>{sc.map((x) => <p key={x.id}>{x.silo} · Envasado terminado el {fechaHoraBo(x.terminado_en)} sin declaración de kilos. Producción debe completar o aclarar el registro. Sin recepción habilitada ni descuento automático.</p>)}</details>}
    {sueltas.map((x) => <Incidente key={x.id} x={x} d={d} ir={ir} />)}
    {docs.length > 1 && <article className="mvCard"><label>Documento por recibir<select value={doc!.documento_id} onChange={(e) => { setId(e.target.value); setOtra(false); }}>{docs.map((x) => <option key={x.documento_id} value={x.documento_id}>{x.documento} · {x.producto} · {envases(x.presentacion, x.unidades)}</option>)}</select></label></article>}
    {!doc ? (sueltas.length ? null : <article><h2>Sin entregas pendientes</h2><p>Producción no tiene envasados por recibir. Se conserva un solo registro de cada entrega.</p><button type="button" onClick={() => ir('historial')}>Consultar historial</button></article>)
      : deDoc && !(otra && deDoc.estado === 'en_revision') ? <Incidente x={deDoc} d={d} ir={ir} verificar={d.registra ? () => setOtra(true) : undefined} />
        : d.registra ? <Recepcion key={doc.documento_id} doc={doc} d={d} ir={ir} /> : <article><h2>Recibir de Producción</h2><p>{doc.documento} · {doc.producto} · {envases(doc.presentacion, doc.unidades)}. La recibe Almacén.</p></article>}
  </>);
}

function Recepcion({ doc, d, ir }: { doc: DocumentoPendiente; d: Datos; ir: Ir }) {
  const enviar = useEnvio(ir), un = doc.kg_unidad ?? 0, previa = d.v.revisiones.find((x) => (x.corregido_id ?? x.documento_id) === doc.documento_id && x.estado === 'corregida');
  const varios = doc.lotes.length > 1, [lote, setLote] = useState(varios ? '' : doc.lotes[0]!.lote_id), esp = doc.lotes.find((x) => x.lote_id === lote) ?? doc, declarados = d.v.declarados[doc.documento_id] ?? [];
  const [dest, setDest] = useState(d.sectores[0]?.id ?? ''), [metodo, setMetodo] = useState('nominal'), [com, setCom] = useState(''), [np, setNp] = useState('0'), [pesos, setPesos] = useState<string[]>([]), [par, setPar] = useState<string[]>([]), [mn, setMn] = useState(''), [mk, setMk] = useState(''), [hora, setHora] = useState(ahoraBo), [obs, setObs] = useState('');
  const n = n0(com), k = Math.min(30, Math.max(0, Math.floor(n0(np)))), directa = dest.startsWith('camion:') || dest.startsWith('nota:'), saco = doc.presentacion.startsWith('saco') ? 'Sacos' : 'Envases';
  const kp = par.slice(0, k).map(n0), kw = pesos.slice(0, n).map(n0), suma = (a: number[]) => a.reduce((t, x) => t + x, 0);
  const mal = com === '' ? '' : reglaHora(hora) ?? (!Number.isInteger(n) || n < 0 || n > 1000 || !Number.isInteger(n0(np)) || n0(np) < 0 || n0(np) > 30 ? 'Revise las unidades y los parciales. Admite hasta 1.000 completos y 30 parciales.' : n + k === 0 ? 'Indique lo recibido.'
    : kp.length < k || kp.some((x) => !(x > 0 && x < un)) ? `Pese cada parcial por separado. Debe ser mayor a cero y menor a ${kg(un)}.` : metodo === 'individual' && (kw.length < n || kw.some((x) => !(x > 0))) ? 'Complete los pesajes individuales.'
      : metodo === 'muestreo' && n > 0 && (!Number.isInteger(n0(mn)) || n0(mn) < 1 || n0(mn) > n || !(n0(mk) > 0)) ? 'Revise el número y el peso de los sacos muestreados.' : varios && !lote && k > 0 ? 'Elija el lote al que pertenece cada parcial.' : null);
  const q = mal != null ? 0 : r2(suma(kp) + (metodo === 'individual' ? suma(kw) : metodo === 'muestreo' && n ? (n * n0(mk)) / n0(mn) : n * un)), orden = (a: number[]) => [...a].sort((x, y) => x - y).join();
  const difKg = r2(q - esp.kg), difU = n + k - esp.unidades, dif = mal == null && (Math.abs(difKg) > 0.05 || difU !== 0 || orden(kp) !== orden(declarados.map(Number))), falta = dif && obs.trim().length < 5;
  const lugarD = directa ? d.pendientes.destinos.find((x) => `${x.tipo}:${x.id}` === dest)?.texto ?? '' : nombre(d.sectores.find((s) => s.id === dest)), listo = mal == null && !falta && !!dest && !(dif && varios && !lote);
  const datos = (uid: string) => { const [tipo, idD] = directa ? dest.split(':') : ['', '']; return { uid, documento_tipo: doc.documento_tipo, documento_id: doc.documento_id, lote_id: lote, modalidad: doc.entrego_id === d.v.yo || !doc.entrego_id ? 'unico' : 'dos', metodo, completos: n, parciales: kp,
    pesos: metodo === 'individual' ? [...kw, ...kp] : undefined, muestra_n: metodo === 'muestreo' && n ? n0(mn) : undefined, muestra_kg: metodo === 'muestreo' && n ? n0(mk) : undefined, destino: directa ? 'directa' : 'sector', sector_id: directa ? '' : dest, asignacion_id: tipo === 'camion' ? idD : '', nota_id: tipo === 'nota' ? idD : '', ocurrido_en: aIso(hora), observacion: obs.trim() }; };
  const nota = `${n} ${n === 1 ? 'completo' : 'completos'}${k ? ` + ${k === 1 ? 'parcial de' : 'parciales de'} ${kp.map(kg).join(', ')}` : ''} · ${kg(q)} · Diferencia ${kg(difKg)} · ${difU} ${Math.abs(difU) === 1 ? 'envase' : 'envases'}`;
  function mandar(e: FormEvent) {
    e.preventDefault(); if (!listo) return;
    const cuerpo = <Resumen lote={`${doc.documento} · ${doc.producto} · ${doc.lotes.map((x) => x.codigo).join(', ')}`} ruta={`En entrega → ${lugarD}`} nota={nota} efecto={dif ? 'Queda pendiente de conciliación. No se modifica el Kardex ni el saldo.' : 'Ingreso al almacén sin generar una nueva producción.'} pie={fechaHoraBo(aIso(hora))} />;
    if (dif) enviar('Recepción de producción', cuerpo, 'Dejar pendiente', 'alm_revisar_entrega', (uid) => ({ p_datos: { ...datos(uid), motivo: obs.trim() }, p_devolver: false }), 'Diferencia guardada para revisión. Sin asiento de inventario.');
    else enviar('Recepción de producción', cuerpo, 'Confirmar', 'alm_recibir', (uid) => ({ p_datos: datos(uid) }), 'Recepción registrada.');
  }
  const campo = (a: string[], i: number, poner: (x: string[]) => void) => (t: string) => { const c = [...a]; c[i] = t; poner(c); };
  return (<article className="mvCard"><form id="v22-mvForm" onSubmit={mandar} noValidate>
    <h2>Recibir de Producción{previa ? ` · ${previa.folio}` : ''}</h2><p>{doc.lotes.map((x) => x.codigo).join(', ')} · {doc.producto} · {envases(doc.presentacion, doc.unidades)} · {kg(doc.kg)} en entrega</p><p>{previa ? `Corrección de ${previa.documento} · ${previa.correccion}. Verifique otra vez la entrega.` : `${doc.documento}. El embolsado ya fue registrado. Verifique únicamente la entrega.`}</p>
    <div className="grid">
      {varios && <label>Lote<select value={lote} onChange={(e) => setLote(e.target.value)}><option value="">Todos los lotes del documento</option>{doc.lotes.map((x) => <option key={x.lote_id} value={x.lote_id}>{x.codigo} · {envases(doc.presentacion, x.unidades)}</option>)}</select></label>}
      <label>Nave y sector<select value={dest} onChange={(e) => setDest(e.target.value)}>{d.sectores.map((s) => <option key={s.id} value={s.id}>{nombre(s)}</option>)}{d.pendientes.destinos.length > 0 && <optgroup label="Carga directa">{d.pendientes.destinos.map((x) => <option key={x.id} value={`${x.tipo}:${x.id}`}>{x.texto}</option>)}</optgroup>}</select></label>
      <label>Verificación<select value={metodo} onChange={(e) => setMetodo(e.target.value)}><option value="nominal">Peso nominal</option><option value="individual">Pesaje individual</option><option value="muestreo">Muestreo</option></select></label>
      <Numero texto={`${saco} completos`} valor={com} poner={setCom} max={1000} /><Numero texto={`${saco} parciales`} valor={np} poner={setNp} max={30} />
    </div>
    <div id="v22-mvWeights" className="grid">{metodo === 'individual' ? Array.from({ length: Math.min(n, 1000) || 0 }, (_, i) => <Numero key={`w${i}`} texto={`Saco ${i + 1} · kg`} paso={0.01} valor={pesos[i] ?? ''} poner={campo(pesos, i, setPesos)} />) : metodo === 'muestreo' && n > 0 ? <><Numero texto="Sacos muestreados" valor={mn} poner={setMn} /><Numero texto="Peso de la muestra · kg" paso={0.01} valor={mk} poner={setMk} /></> : null}
      {Array.from({ length: k }, (_, i) => <Numero key={`p${i}`} texto={`Parcial ${i + 1} · kg`} paso={0.01} valor={par[i] ?? ''} poner={campo(par, i, setPar)} />)}</div>
    <div className="grid mvExtra"><Momento valor={hora} poner={setHora} /><label>{dif ? 'Motivo de diferencia · obligatorio' : 'Observación · opcional'}<input maxLength={240} value={obs} required={dif} placeholder="Motivo o respaldo" onChange={(e) => setObs(e.target.value)} /></label></div>
    <div id="v22-mvPreview" aria-live="polite">{mal ? <p className="hint warn">{mal}</p> : mal === '' ? null : <div className={`hint${dif ? ' warn' : ''}`}><b>Recepción de producción</b><div className="mvNumbers"><Cifra n="Entregado" v={`${envases(doc.presentacion, esp.unidades)} · ${kg(esp.kg)}`} /><Cifra n="Recibido" v={kg(q)} /><Cifra n="Diferencia" v={kg(difKg)} /></div>{nota}<br /><small>{dif ? 'Queda pendiente de conciliación. No se modifica el Kardex ni el saldo.' : 'Ingreso al almacén sin generar una nueva producción.'}</small></div>}</div>
    <Pie listo={listo} texto={dif ? 'Revisar diferencia' : 'Revisar operación'} />
  </form></article>);
}

/** Lo recibido no coincide con lo declarado: sin asiento hasta que Producción corrija y Almacenes verifique otra vez. */
function Incidente({ x, d, ir, verificar }: { x: Revision; d: Datos; ir: Ir; verificar?: () => void }) {
  const { preguntar, avisar } = useMarco(), router = useRouter(), enProd = x.estado === 'devuelta', a = x.declarado, b = x.recibido, pres = a.presentacion ?? 'saco_50', ua = a.unidades ?? 0, pa = a.parciales ?? [], pb = b.parciales ?? [], cb = b.completos ?? (b.unidades ?? 0) - pb.length;
  const reemplazos = d.pendientes.documentos.filter((y) => y.clase === 'embodegamiento' && y.producto_id === x.producto_id && y.documento_id !== x.documento_id);
  const terminar = (m: string) => { avisar(m); router.refresh(); };
  return (<article><div className="row"><h2 className="grow">{x.documento}{x.lote ? ` · ${x.lote}` : ''}</h2><span className="note">{enProd ? 'En Producción' : 'En revisión'}</span></div>
    <Dato n="Declarado">{envases(pres, ua)} · {kg(a.kg)}</Dato><Dato n="Recibido">{kg(b.kg)}{b.metodo ? ` · ${METODO_CORTO[b.metodo] ?? b.metodo}` : ''}</Dato><Dato n="Peso">{kg(r2(b.kg - a.kg))} de diferencia</Dato><Dato n="Presentación">{cb} de {ua - pa.length} completos · {pb.length} {pb.length === 1 ? 'parcial' : 'parciales'}{pb.length ? ` (${pb.map((y) => kg(Number(y))).join(', ')})` : ''}</Dato>
    <p>{x.motivo}</p>{enProd && <p>Devuelto por {x.devolvio ?? 'Almacenes'} · {fechaHoraBo(x.devuelto_en)}</p>}
    {!enProd && d.registra && <button type="button" className="main" onClick={() => preguntar({ titulo: 'Devolver a Producción', boton: 'Devolver', cuerpo: <><p>Sin cambio de existencias.</p><label>Motivo de la devolución<input name="motivo" required minLength={5} maxLength={300} defaultValue={x.motivo} /></label></>, alAceptar: async (f) => {
      const r = await llamar('alm_revisar_entrega', { p_devolver: true, p_datos: { uid: nuevoUid(), documento_tipo: d.pendientes.documentos.find((y) => y.documento_id === x.documento_id)?.documento_tipo ?? 'envasado', documento_id: x.documento_id, metodo: b.metodo ?? 'nominal', completos: cb, parciales: pb, ...Object.fromEntries(['muestra_n', 'muestra_kg', 'pesos', 'comprobante'].map((c) => [c, (b as unknown as Record<string, unknown>)[c]])), motivo: String(f.get('motivo') ?? '') } });
      if (!r.ok) return r.mensaje; terminar('Devuelto a Producción. Espera su corrección.');
    } })}>Devolver a Producción</button>}
    {enProd && (d.v.corrige && x.devuelto_por !== d.v.yo ? <button type="button" className="main" onClick={() => preguntar({ titulo: 'Corrección de Producción', boton: 'Vincular', cuerpo: <><p>Vincule el documento que confirma la entrega. El original no se modifica. Almacenes verificará nuevamente la entrega.</p><label>Folio corregido de Producción<input name="folio" required minLength={2} maxLength={60} autoComplete="off" /></label><label>Qué se corrigió<input name="detalle" required minLength={5} maxLength={300} autoComplete="off" /></label>
      {!x.viva && <label>Envasado que lo reemplaza<select name="nuevo" required>{reemplazos.map((y) => <option key={y.documento_id} value={y.documento_id}>{y.documento} · {envases(y.presentacion, y.unidades)}</option>)}</select></label>}</>, alAceptar: async (f) => {
      const r = await llamar('alm_corregir_entrega', { p_id: x.id, p_folio: String(f.get('folio') ?? ''), p_detalle: String(f.get('detalle') ?? ''), p_documento_nuevo: f.get('nuevo') ? String(f.get('nuevo')) : null });
      if (!r.ok) return r.mensaje; terminar(`Corrección vinculada · ${String(f.get('folio'))}. Almacenes verifica la nueva entrega.`);
    } })}>Vincular corrección</button> : <p>Producción vincula la corrección con su propia sesión.</p>)}
    {' '}{!enProd && verificar && <button type="button" onClick={verificar}>Verificar otra vez</button>}{' '}<button type="button" onClick={() => ir('historial')}>Historial</button>
  </article>);
}

// ─── Devoluciones ─────────────────────────────────────────────────────────────────────────────────────────────────
function Devoluciones({ d, ir }: { d: Datos; ir: Ir }) {
  const enviar = useEnvio(ir), docs = d.pendientes.documentos.filter((x) => x.clase === 'ingreso'), [id, setId] = useState(docs[0]?.documento_id ?? ''), doc = docs.find((x) => x.documento_id === id) ?? docs[0];
  const [dest, setDest] = useState(d.sectores[0]?.id ?? ''), [cant, setCant] = useState(''), [hora, setHora] = useState(ahoraBo), [obs, setObs] = useState('');
  if (!doc) return <SinDocumentos ir={ir}>No hay devoluciones autorizadas por ubicar.</SinDocumentos>;
  const granel = doc.presentacion === 'granel', n = n0(cant), total = renglones(d.p).dentro.filter((x) => x.producto === doc.producto).reduce((t, x) => t + x.kg, 0), lugarD = nombre(d.sectores.find((s) => s.id === dest));
  const mal = cant === '' ? null : reglaHora(hora) ?? (n !== (granel ? doc.kg : doc.unidades) ? 'No coincide con la devolución autorizada. Verifique el documento antes de recibir.' : null), listo = cant !== '' && !mal && !!dest;
  function mandar(e: FormEvent) {
    e.preventDefault(); if (!listo) return;
    enviar('Devolución', <Resumen lote={`${doc!.producto} · ${doc!.lotes.map((x) => x.codigo).join(', ')}`} ruta={`${doc!.documento} → ${lugarD}`} nota={`${granel ? '' : `${envases(doc!.presentacion, n)} · `}${kg(doc!.kg)}`} efecto="Queda ubicada la devolución autorizada, una sola vez." pie={fechaHoraBo(aIso(hora))} />, 'Confirmar', 'alm_recibir', (uid) => ({ p_datos: {
      uid, documento_tipo: doc!.documento_tipo, documento_id: doc!.documento_id, lote_id: doc!.lotes.length === 1 ? doc!.lotes[0]!.lote_id : '', modalidad: 'unico', metodo: granel ? undefined : 'nominal', completos: granel ? undefined : n, parciales: [], destino: 'sector', sector_id: dest, ocurrido_en: aIso(hora), observacion: obs.trim() } }), 'Devolución ubicada.');
  }
  return (<article><form id="v22-internalForm" onSubmit={mandar} noValidate>
    <label>Documento de devolución<select value={doc.documento_id} onChange={(e) => { setId(e.target.value); setCant(''); setObs(''); }}>{docs.map((x) => <option key={x.documento_id} value={x.documento_id}>{x.documento} · {x.producto}</option>)}</select></label>
    <div id="v22-intBody"><div className="hint"><b>{doc.producto} · {doc.lotes.map((x) => x.codigo).join(', ')}</b><br />{doc.documento} → {lugarD}<br />Retorno autorizado. Las restricciones de Calidad del lote se conservan.</div>
      <div className="grid"><label>Nave y sector<select value={dest} onChange={(e) => setDest(e.target.value)}>{d.sectores.map((s) => <option key={s.id} value={s.id}>{nombre(s)}</option>)}</select></label><Numero texto={granel ? 'Kilogramos recibidos' : doc.presentacion.startsWith('saco') ? 'Sacos recibidos' : 'Envases recibidos'} valor={cant} poner={setCant} paso={granel ? 0.1 : 1} /></div></div>
    <div className="grid mvExtra"><Momento valor={hora} poner={setHora} /><label>Observación · opcional<input maxLength={200} value={obs} onChange={(e) => setObs(e.target.value)} /></label></div>
    <div aria-live="polite">{mal ? <div className="hint warn">{mal}</div> : listo ? <div className="hint"><b>Devolución</b><div className="mvNumbers"><Cifra n="Saldo del producto" v={kg(r2(total))} /><Cifra n="Ingreso" v={kg(doc.kg)} /><Cifra n="Saldo resultante" v={kg(r2(total + doc.kg))} /></div>Se suma solo la devolución autorizada.</div> : null}</div>
    <Pie listo={listo} />
  </form></article>);
}

// ─── Reenvasado ───────────────────────────────────────────────────────────────────────────────────────────────────
const PESO: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200 };
function Reenvasar({ d, ir }: { d: Datos; ir: Ir }) {
  const enviar = useEnvio(ir), filas = useMemo(() => renglones(d.p).dentro.filter((x) => x.situacion === 'libre' && x.sector_id && x.presentacion !== 'granel' && x.libres > 0), [d.p]);
  const [clave, setClave] = useState(filas[0]?.clave ?? ''), x = filas.find((y) => y.clave === clave) ?? filas[0], otra = x?.presentacion === 'big_bag_1200' ? 'saco_50' : 'big_bag_1200';
  const [pres, setPres] = useState(''), [ent, setEnt] = useState(''), [sal, setSal] = useState(''), [hora, setHora] = useState(ahoraBo), [obs, setObs] = useState('');
  if (!x) return <SinDocumentos ir={ir}>No hay lotes en envases, libres y ubicados, para reenvasar.</SinDocumentos>;
  const nueva = pres && pres !== x.presentacion ? pres : otra, un = x.kgUnidad ?? 0, n = n0(ent), m = n0(sal), q = r2(n * un), total = filas.length ? renglones(d.p).dentro.filter((y) => y.grupo === x.grupo).reduce((t, y) => t + y.kg, 0) : 0;
  const mal = ent === '' || sal === '' ? null : reglaHora(hora) ?? (!Number.isInteger(n) || n <= 0 ? 'Revise la cantidad indicada.' : n > x.libres ? `Revise las unidades disponibles y apartadas para carga. Disponibles · ${x.libres}` : !Number.isInteger(m) || m <= 0 || Math.abs(q - m * PESO[nueva]!) > 0.05 ? `Diferencia de ${kg(r2(m * PESO[nueva]! - q))}. Revise la conversión. No se ajustará el peso.` : null);
  const listo = ent !== '' && sal !== '' && !mal, nota = `${n} × ${kg(un)} → ${m} × ${kg(PESO[nueva]!)}`, limpiar = () => { setEnt(''); setSal(''); };
  function mandar(e: FormEvent) {
    e.preventDefault(); if (!listo || !x) return;
    enviar('Reenvasado', <Resumen lote={`${x.producto} · ${x.codigo}`} ruta={`${x.lugar} · Misma ubicación`} nota={nota} efecto="Mismo producto y peso. Se conserva el lote de origen en el documento." pie={fechaHoraBo(aIso(hora))} />, 'Confirmar', 'alm_reenvasar', (uid) => ({ p_datos: { uid, lote_id: x.lote_id, origen_sector_id: x.sector_id, sector_id: x.sector_id, completos: n, parciales: [], presentacion: nueva, envases: m, ocurrido_en: aIso(hora), observacion: obs.trim() } }), 'Reenvasado registrado. El peso del producto no cambió.');
  }
  return (<article><form id="v22-internalForm" onSubmit={mandar} noValidate>
    <label>Producto · lote de origen<select value={x.clave} onChange={(e) => { setClave(e.target.value); setPres(''); limpiar(); setObs(''); }}>{filas.map((y) => <option key={y.clave} value={y.clave}>{y.producto} · {y.codigo} · {y.lugar} · {y.detalle}</option>)}</select></label>
    <div id="v22-intBody"><div className="hint"><b>{x.producto} · {x.codigo}</b><br />{x.lugar} · Misma ubicación<br />{nombreEnvase(x.presentacion)} → {nombreEnvase(nueva)} · Solo producto ya envasado.</div>
      <div className="grid"><Numero texto="Envases de origen" valor={ent} poner={setEnt} /><Numero texto="Envases obtenidos" valor={sal} poner={setSal} /><label>Presentación nueva<select value={nueva} onChange={(e) => { setPres(e.target.value); setSal(''); }}>{Object.keys(PESO).filter((k) => k !== x.presentacion).map((k) => <option key={k} value={k}>{nombreEnvase(k)}</option>)}</select></label></div><small>Conserve el peso total. Los envases parciales permanecen en origen.</small></div>
    <div className="grid mvExtra"><Momento valor={hora} poner={setHora} /><label>Observación · opcional<input maxLength={200} value={obs} onChange={(e) => setObs(e.target.value)} /></label></div>
    <div aria-live="polite">{mal ? <div className="hint warn">{mal}</div> : listo ? <div className="hint"><b>Reenvasado</b><div className="mvNumbers"><Cifra n="Saldo del producto" v={kg(r2(total))} /><Cifra n="Peso reenvasado" v={kg(q)} /><Cifra n="Saldo resultante" v={kg(r2(total))} /></div>Mismo producto y peso. Se conserva el lote de origen en el documento.<br />Identificador de destino · {x.codigo.replace(/-R\d+$/, '')}-R#</div> : null}</div>
    <Pie listo={listo} />
  </form></article>);
}

// ─── Salidas especiales ───────────────────────────────────────────────────────────────────────────────────────────
const TIPO_SALIDA: Record<string, string> = { muestra: 'Muestra', merma: 'Merma', rotura: 'Deterioro', reproceso: 'Reproceso', otro: 'Otra salida' };
function Salidas({ d, ir }: { d: Datos; ir: Ir }) {
  const enviar = useEnvio(ir), docs = d.v.salidas, [id, setId] = useState(docs[0]?.id ?? ''), s = docs.find((x) => x.id === id) ?? docs[0], filas = useMemo(() => renglones(d.p).dentro, [d.p]);
  const [org, setOrg] = useState(''), [cant, setCant] = useState(''), [hora, setHora] = useState(ahoraBo), [obs, setObs] = useState('');
  if (!s) return <article><h2>Sin operaciones disponibles</h2><p>No hay salidas especiales pedidas ni autorizadas.</p><div className="row"><button type="button" onClick={() => ir('historial')}>Abrir historial</button><Link className="bt" href="/lotes/ajustes#salidas">Pedir una salida</Link></div></article>;
  const lugares = filas.filter((x) => x.lote_id === s.lote_id && x.sector_id), o = lugares.find((x) => x.sector_id === org) ?? lugares.find((x) => x.kg >= s.kg) ?? lugares[0], granel = s.presentacion === 'granel', meta = granel ? s.kg : s.unidades ?? 0, espera = s.estado === 'pedida', sinLugar = !o;
  const traba = espera ? 'Falta autorización. No se permite descontar existencias.' : sinLugar ? 'El lote no tiene ubicación confirmada. Confírmela en Transferencias.' : o.situacion === 'conteo' ? 'Ubicación en conteo. Operación temporalmente bloqueada.' : o.kg - o.apartadoKg < s.kg - 0.05 ? 'El origen ya no dispone de la cantidad autorizada.' : null;
  const total = filas.filter((x) => x.grupo === (o ?? filas.find((y) => y.lote_id === s.lote_id))?.grupo).reduce((t, x) => t + x.kg, 0), n = n0(cant), mal = cant === '' ? null : reglaHora(hora) ?? (n !== meta ? 'La entrega debe coincidir con la autorización vigente y su presentación.' : null), listo = !traba && cant !== '' && !mal;
  function mandar(e: FormEvent) {
    e.preventDefault(); if (!listo || !o || !s) return;
    enviar('Salida especial', <Resumen lote={`${s.producto} · ${s.codigo}`} ruta={`${o.lugar} → ${s.destinatario}`} nota={`${granel ? '' : `${envases(s.presentacion, n)} · `}${kg(s.kg)}`} efecto="Se descuenta una sola vez del origen." pie={fechaHoraBo(aIso(hora))} />, 'Confirmar', 'alm_salida_entregar', (uid) => ({ p_datos: { uid, salida_id: s.id, origen_sector_id: o.sector_id, ocurrido_en: aIso(hora), observacion: obs.trim() } }), `Salida especial registrada · ${s.referencia}.`);
  }
  return (<article><form id="v22-internalForm" onSubmit={mandar} noValidate>
    <label>Autorización de salida<select value={s.id} onChange={(e) => { setId(e.target.value); setCant(''); setOrg(''); setObs(''); }}>{docs.map((x) => <option key={x.id} value={x.id}>{x.referencia ?? 'Pendiente de autorización'} · {TIPO_SALIDA[x.tipo] ?? x.tipo} · {x.codigo}</option>)}</select></label>
    <div id="v22-intBody"><div className={`hint${traba ? ' warn' : ''}`}><b>{s.producto} · {s.codigo}</b><br />{o?.lugar ?? 'Ubicación pendiente'} → {s.destinatario}<br />{s.motivo}{traba ? ` ${traba}` : ''}</div>
      {!traba && <div className="grid"><Numero texto={granel ? 'Kilogramos entregados' : s.presentacion.startsWith('saco') ? 'Sacos entregados' : 'Envases entregados'} valor={cant} poner={setCant} paso={granel ? 0.1 : 1} /><label>Referencia<input disabled value={`${s.referencia} · ${granel ? kg(s.kg) : `${envases(s.presentacion, s.unidades ?? 0)}, ${kg(s.kg)}`}`} /></label>
        {lugares.length > 1 && <label>Sector de origen<select value={o!.sector_id!} onChange={(e) => setOrg(e.target.value)}>{lugares.map((x) => <option key={x.clave} value={x.sector_id!}>{x.lugar} · {kg(x.kg)}</option>)}</select></label>}</div>}</div>
    {!traba && <>
      <div className="grid mvExtra"><Momento valor={hora} poner={setHora} /><label>Observación · opcional<input maxLength={200} value={obs} onChange={(e) => setObs(e.target.value)} /></label></div>
      <div aria-live="polite">{mal ? <div className="hint warn">{mal}</div> : listo ? <div className="hint"><b>Salida especial · {s.referencia}</b><div className="mvNumbers"><Cifra n="Saldo del producto" v={kg(r2(total))} /><Cifra n="Egreso" v={kg(s.kg)} /><Cifra n="Saldo resultante" v={kg(r2(total - s.kg))} /></div>Se descuenta una sola vez del origen.</div> : null}</div>
      <Pie listo={listo} /></>}
  </form></article>);
}

// ─── Historial ────────────────────────────────────────────────────────────────────────────────────────────────────
interface Hecho { clave: string; ref: string; titulo: string; producto: string; producto_id: string; lote: string; cuando: string; registro: string; estado: string; nota: string; ruta: string; efecto: string; detalle: string; quien: string; kardex: string | null; anular: string | null }
export function hechos(d: Pick<Datos, 'hechas' | 'v' | 'firmas' | 'registra' | 'anulaTodo'>): Hecho[] {
  const firma = (id: string | null) => d.firmas[id ?? ''] ?? 'Sin dato', ops = d.hechas.map((o): Hecho => {
    const titulo = o.tipo === 'transferencia' ? (o.origen ? 'Transferencia' : 'Confirmar ubicación') : o.tipo === 'embodegamiento' ? 'Recepción de producción' : o.tipo === 'ingreso' ? (o.documento.startsWith('Inventario') ? 'Confirmar ubicación' : 'Devolución') : o.tipo === 'reenvasado' ? 'Reenvasado' : o.tipo === 'salida' ? 'Salida especial' : 'Confirmar origen';
    const pres = String(o.detalle?.presentacion_nueva ?? o.lote?.presentacion ?? 'saco_50'), par = Array.isArray(o.parciales) ? o.parciales.map(Number).filter((x) => x > 0) : [], a = nombre(o.sector) || (o.silo ? `Silo ${o.silo.codigo}` : o.destino_tipo === 'directa' ? 'Carga directa' : String(o.detalle?.destinatario ?? 'Salida'));
    return { clave: o.id, ref: refOperacion(o.tipo, o.id), titulo, producto: o.producto?.nombre ?? '', producto_id: o.producto?.id ?? '', lote: o.lote?.codigo ?? '', cuando: o.ocurrido_en, registro: o.registrado_en, estado: o.estado === 'anulada' ? 'Anulado' : o.estado === 'con_diferencia' ? 'Por conciliar' : 'Registrado',
      nota: `${o.recibido_unidades == null || pres === 'granel' ? '' : `${envases(pres, o.recibido_unidades)}${par.length ? ` (${par.length} ${par.length === 1 ? 'parcial' : 'parciales'})` : ''} · `}${kg(Number(o.recibido_kg))}`, ruta: `${nombre(o.origen) || (o.tipo === 'transferencia' ? 'Ubicación pendiente' : o.documento)} → ${o.tipo === 'origen' ? 'Salida ya descontada' : a}`,
      efecto: o.estado === 'anulada' ? `Anulada · ${o.motivo_anulacion ?? ''}` : o.tipo === 'transferencia' ? (o.origen ? 'Se registran salida y entrada con la misma referencia.' : 'Solo cambia la ubicación asignada.') : o.tipo === 'embodegamiento' ? 'Ingreso al almacén sin generar una nueva producción.' : o.tipo === 'reenvasado' ? 'Mismo producto y peso, en otro envase.' : o.tipo === 'salida' ? 'Descontado una sola vez del origen.' : o.tipo === 'ingreso' ? 'Se ubicó el documento de ingreso.' : 'Se confirmó de qué sector salió.',
      detalle: [METODO_CORTO[o.metodo] ?? o.metodo, o.documento, o.observacion].filter(Boolean).join(' · '), quien: o.entregado_por && o.entregado_por !== o.recibido_por ? `Entregó ${firma(o.entregado_por)} · Recibió ${firma(o.recibido_por)}` : firma(o.recibido_por), kardex: o.estado === 'anulada' ? null : o.id,
      anular: d.registra && o.estado !== 'anulada' && !['reenvasado', 'salida'].includes(o.tipo) && !o.detalle?.conteo && o.destino_tipo !== 'silo' && (o.recibido_por === d.v.yo || d.anulaTodo) ? o.id : null };
  });
  const rev = d.v.revisiones.filter((x) => x.estado !== 'recibida' || x.folio).map((x): Hecho => ({ clave: x.id, ref: `${x.lote ?? 'Entrega'} · R${x.revision}`, titulo: 'Recepción de producción', producto: x.producto, producto_id: x.producto_id, lote: x.lote ?? '', cuando: x.registrado_en, registro: x.registrado_en, estado: x.estado === 'en_revision' ? 'Por conciliar' : 'Devuelto',
    nota: `Recibido ${kg(x.recibido.kg)} · Declarado ${kg(x.declarado.kg)}`, ruta: `${x.documento} → Sin recepción`, efecto: 'Entrega sin aplicar al saldo. No se registró ningún ajuste.', kardex: null, anular: null,
    detalle: [METODO_CORTO[x.recibido.metodo ?? ''], x.motivo, x.devuelto_en && `Devuelto por ${x.devolvio ?? 'Almacenes'} el ${fechaHoraBo(x.devuelto_en)}`, x.folio && `Folio vinculado · ${x.folio} · ${x.correccion} · ${x.corrigio ?? 'Producción'} el ${fechaHoraBo(x.corregido_en)}`].filter(Boolean).join(' · '), quien: x.por ?? 'Sin dato' }));
  return [...ops, ...rev].sort((a, b) => b.registro.localeCompare(a.registro));
}
function Historial({ d, busca }: { d: Datos; busca: string }) {
  const { preguntar, avisar } = useMarco(), router = useRouter(), [q, setQ] = useState(busca), [tipo, setTipo] = useState('Todas'), [est, setEst] = useState('Todos'), todos = useMemo(() => hechos(d), [d]);
  const ver = todos.filter((x) => (!q.trim() || llano(`${x.producto} ${x.ref} ${x.lote} ${x.detalle}`).includes(llano(q.trim()))) && (tipo === 'Todas' || x.titulo === tipo) && (est === 'Todos' || x.estado === est));
  return (<article><div className="row"><h2 className="grow">Historial interno</h2><Link className="bt" href="/lotes/movimientos/general">Kardex general →</Link></div><p>Solo operaciones internas y entregas de Producción. Báscula y despachos se consultan en el Kardex.</p>
    <div className="grid"><label>Producto, lote o documento<input type="search" value={q} maxLength={60} placeholder="Ej. TR-3F2A9C" onChange={(e) => setQ(e.target.value)} /></label>
      <label>Operación<select value={tipo} onChange={(e) => setTipo(e.target.value)}>{['Todas', 'Transferencia', 'Confirmar ubicación', 'Devolución', 'Reenvasado', 'Salida especial', 'Recepción de producción'].map((x) => <option key={x}>{x}</option>)}</select></label>
      <label>Estado<select value={est} onChange={(e) => setEst(e.target.value)}>{['Todos', 'Registrado', 'Por conciliar', 'Devuelto'].map((x) => <option key={x}>{x}</option>)}</select></label></div><hr />
    <div>{ver.length === 0 ? <p>Sin operaciones para los filtros seleccionados.</p> : ver.map((x) => (<details className="mvRow" key={x.clave}><summary className="line"><div><b>{x.ref} · {x.titulo}</b><br /><small>{fechaHoraBo(x.cuando)}</small></div><div>{x.producto}<br /><small>{x.lote}</small></div><div><b>{x.nota}</b></div><span className={x.estado === 'Por conciliar' || x.estado === 'Devuelto' ? 'note' : 'tag'}>{x.estado} ⌄</span></summary>
      <div className="mvDoc"><b>{x.ruta}</b><p>{x.efecto}</p><p>{x.detalle}</p><small>Responsable · {x.quien}<br />Hora efectiva · {fechaHoraBo(x.cuando)}　Registro · {fechaHoraBo(x.registro)}</small>
        <div className="mvExtra row">{x.kardex && <Link className="bt" href={`/lotes/movimientos?${new URLSearchParams({ producto: x.producto_id, operacion: x.kardex, desde: fechaBo(x.cuando).split('/').reverse().join('-'), de: 'operaciones' })}`}>Ver en Kardex →</Link>}
          {x.anular && <button type="button" onClick={() => preguntar({ titulo: `Anular ${x.ref}`, boton: 'Anular', cuerpo: <><p>El registro original se conserva y el producto vuelve a su lugar anterior.</p><label>Motivo<input name="motivo" required minLength={5} maxLength={200} /></label></>, alAceptar: async (f) => { const r = await llamar('alm_anular', { p_id: x.anular, p_motivo: String(f.get('motivo') ?? '') }); if (!r.ok) return r.mensaje; avisar('Operación anulada. El registro original se conserva.'); router.refresh(); } })}>Anular</button>}</div></div></details>))}</div></article>);
}
