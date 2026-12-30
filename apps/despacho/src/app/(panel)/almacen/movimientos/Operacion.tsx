'use client';
import { CampoFechaHora } from '@/componentes/CampoHora';
import { useRouter } from 'next/navigation';
import { useRef, useState, type FormEvent, type ReactNode } from 'react';
import { nuevoUid } from '@/app/planta/Teclado';
import { useConfirmar } from '@/componentes/Confirmar';
import { Req } from '@/componentes/Obligatorio';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import {
  METODOS_RECEPCION, calcularRecibido, detalleEnvases, envases, kg, leerPesos, partesLote, textoDiferencia,
  type DocumentoPendiente, type LoteExistencia, type MetodoRecepcion, type OrigenPendiente, type PendientesAlmacen,
} from '@/lib/almacenes';
import { leerKg } from '@/lib/pesos';
import { registrarOperacion } from './acciones';

export interface SectorOpcion { id: string; nave: string; sector: string }
type Tipo = Parameters<typeof registrarOperacion>[0];
const aIso = (local: string) => new Date(`${local}:00-04:00`).toISOString();
const entero = (t: string) => (t.trim() === '' ? 0 : /^\d+$/.test(t.trim().replace(/\./g, '')) ? Number(t.trim().replace(/\./g, '')) : NaN);

/** Envío único: conserva el uid hasta que la base responde, así un reintento no duplica. */
function useOperacion(tipo: Tipo, alTerminar: string) {
  const router = useRouter(), uid = useRef(''), [estado, setEstado] = useState<Resultado | null>(null), [ocupado, setOcupado] = useState(false);
  const { pedir, dialogo } = useConfirmar();
  async function enviar(datos: Record<string, unknown>, pregunta: { titulo: string; texto: string; accion: string }) {
    setEstado(null);
    if (!(await pedir(pregunta)).ok) return;
    uid.current ||= nuevoUid();
    setOcupado(true);
    let r: Resultado;
    try { r = await registrarOperacion(tipo, { ...datos, uid: uid.current }); }
    catch { r = { ok: false, mensaje: 'No hubo respuesta. Sus datos siguen aquí: vuelva a confirmar. Si ya se guardó, no se duplicará.' }; }
    setOcupado(false);
    if (r.ok) { uid.current = ''; router.push(`${alTerminar}${alTerminar.includes('?') ? '&' : '?'}ok=${encodeURIComponent(r.mensaje)}`); router.refresh(); }
    else setEstado(r);
  }
  return { enviar, estado, setEstado, ocupado, dialogo };
}
const Fallo = ({ e }: { e: Resultado | null }) => (e && !e.ok ? <div role="alert" className="mensaje-error">{e.mensaje}</div> : null);

function Pastillas<T extends string>({ titulo, nombre, valor, poner, opciones, ayuda }: { titulo: string; nombre: string; valor: T | ''; poner: (v: T) => void; opciones: { id: T; nombre: string; apagada?: boolean }[]; ayuda?: ReactNode }) {
  return (<fieldset className="campo-grupo"><legend className="etiqueta-campo">{titulo} <Req /></legend>
    <div className="pastillas">{opciones.map((o) => <label key={o.id} className="pastilla"><input type="radio" name={nombre} value={o.id} checked={valor === o.id} disabled={o.apagada} onChange={() => poner(o.id)} /><span>{o.nombre}</span></label>)}</div>
    {ayuda && <span className="ayuda-campo">{ayuda}</span>}</fieldset>);
}

function CampoSector({ sectores, valor, poner, menos }: { sectores: SectorOpcion[]; valor: string; poner: (v: string) => void; menos?: string }) {
  const libres = sectores.filter((s) => s.id !== menos), naves = [...new Set(libres.map((s) => s.nave))], [elegida, setNave] = useState('');
  const nave = libres.find((s) => s.id === valor)?.nave ?? (naves.includes(elegida) ? elegida : naves.length === 1 ? naves[0]! : '');
  return (<div className="alm-campos">
    <label><span className="etiqueta-campo">Nave <Req /></span><select value={nave} aria-required="true" onChange={(e) => { setNave(e.target.value); poner(''); }}><option value="">Elija</option>{naves.map((n) => <option key={n}>{n}</option>)}</select></label>
    <label><span className="etiqueta-campo">Sector <Req /></span><select value={valor} aria-required="true" disabled={!nave} onChange={(e) => poner(e.target.value)}><option value="">{nave ? 'Elija' : 'Primero la nave'}</option>{libres.filter((s) => s.nave === nave).map((s) => <option key={s.id} value={s.id}>{s.sector}</option>)}</select></label>
  </div>);
}
const nombreSector = (s: SectorOpcion[], id: string) => { const x = s.find((y) => y.id === id); return x ? `${x.nave} · ${x.sector}` : 'Por elegir'; };

/** Ingreso (devolución, inventario inicial) y embodegamiento: confirma dónde queda lo que ya entró al libro. */
export function Recibir({ d, sectores, destinos, yo, jefe, ahora, volver }: { d: DocumentoPendiente; sectores: SectorOpcion[]; destinos: PendientesAlmacen['destinos']; yo: string; jefe: boolean; ahora: string; volver: string }) {
  const granel = d.presentacion === 'granel', emb = d.clase === 'embodegamiento', mio = d.entrego_id === yo;
  const puedeUnico = mio || jefe, puedeDos = !!d.entrego_id && !mio;
  const { enviar, estado, setEstado, ocupado, dialogo } = useOperacion('recibir', volver);
  const [lote, setLote] = useState(d.lotes.length === 1 ? d.lotes[0]!.lote_id : '');
  const [modalidad, setModalidad] = useState<'unico' | 'dos' | ''>(!emb ? 'unico' : puedeUnico && !puedeDos ? 'unico' : puedeDos && !puedeUnico ? 'dos' : '');
  const [metodo, setMetodo] = useState<MetodoRecepcion | ''>('');
  const [completos, setCompletos] = useState(''), [parciales, setParciales] = useState(''), [pesos, setPesos] = useState(''), [total, setTotal] = useState(''), [comprobante, setComprobante] = useState('');
  const [mn, setMn] = useState(''), [mk, setMk] = useState('');
  const [destino, setDestino] = useState<'sector' | 'directa'>('sector'), [sector, setSector] = useState(''), [salida, setSalida] = useState(''), [posicion, setPosicion] = useState('');
  const [hora, setHora] = useState(ahora), [obs, setObs] = useState('');
  const elegido = d.lotes.find((l) => l.lote_id === lote), esp = elegido ?? { unidades: d.unidades, kg: d.kg };
  const lp = leerPesos(parciales), lw = leerPesos(pesos), kgTotal = leerKg(total), kgMuestra = leerPesos(mk);
  const c = granel ? { unidades: 0, kg: esp.kg, error: null } : !metodo ? null
    : lp === null || lw === null ? { unidades: 0, kg: null, error: 'Revise los pesos: use solo números, separados por un espacio.' }
      : calcularRecibido({ metodo, completos: entero(completos), parciales: lp, pesos: lw, totalKg: kgTotal, muestraN: entero(mn) || null, muestraKg: kgMuestra?.[0] ?? null }, d.kg_unidad ?? 0, esp);
  const dif = c?.kg != null && !granel ? textoDiferencia(d.presentacion, c.unidades - esp.unidades, c.kg - esp.kg) : null;
  const aDonde = destino === 'sector' ? nombreSector(sectores, sector) : destinos.find((x) => x.id === salida)?.texto ?? 'Por elegir';
  const cantidad = c?.kg != null ? (granel ? kg(c.kg) : `${envases(d.presentacion, c.unidades)}, ${kg(c.kg)}`) : 'Por completar';

  function alEnviar(e: FormEvent) {
    e.preventDefault();
    const falta = emb && !modalidad ? 'Elija quién recibe.' : !granel && !metodo ? 'Elija cómo se comprobó la cantidad.' : c?.error ? c.error
      : metodo === 'individual' && !lw?.length && comprobante.trim().length < 3 ? 'Escriba el número del comprobante de balanza.'
      : destino === 'sector' && !sector ? 'Elija la nave y el sector.' : destino === 'directa' && !salida ? 'Elija el camión o la nota.' : !hora ? 'Escriba cuándo se recibió.'
        : dif && d.lotes.length > 1 && !lote ? 'La cantidad no coincide y hay varios lotes. Elija un lote y recíbalo por separado.'
          : dif && obs.trim().length < 5 ? 'La cantidad no coincide con lo declarado. Escriba qué pasó.' : lp?.length && !lote ? 'Elija el lote al que pertenece cada parcial.' : null;
    if (falta) return setEstado({ ok: false, mensaje: falta });
    const s = destinos.find((x) => x.id === salida);
    void enviar({
      documento_tipo: d.documento_tipo, documento_id: d.documento_id, lote_id: lote, modalidad: modalidad || 'unico', metodo: metodo || undefined, completos: granel ? undefined : entero(completos), parciales: lp ?? [],
      pesos: metodo === 'individual' && lw?.length ? lw : undefined, kg_total: metodo === 'individual' && !lw?.length ? kgTotal : undefined, comprobante: metodo === 'individual' ? comprobante.trim() : undefined,
      muestra_n: metodo === 'muestreo' ? entero(mn) : undefined, muestra_kg: metodo === 'muestreo' ? kgMuestra?.[0] : undefined,
      destino, sector_id: destino === 'sector' ? sector : '', asignacion_id: destino === 'directa' && s?.tipo === 'camion' ? s.id : '', nota_id: destino === 'directa' && s?.tipo === 'nota' ? s.id : '',
      posicion: destino === 'sector' ? posicion : '', ocurrido_en: aIso(hora), observacion: obs.trim(),
    }, { titulo: '¿Confirmar la recepción?', texto: `${d.documento}. ${cantidad}, a ${aDonde}.${dif ? ` Con diferencia: ${dif}. El saldo del libro no cambia.` : ''}`, accion: 'Sí, confirmar' });
  }

  return (<div className="alm-operar"><form onSubmit={alEnviar} noValidate id="alm-form">
    <Fallo e={estado} />
    {d.lotes.length > 1 && <label><span className="etiqueta-campo">Lote</span><select value={lote} onChange={(e) => setLote(e.target.value)}><option value="">Todos los lotes del documento</option>{d.lotes.map((l) => <option key={l.lote_id} value={l.lote_id}>{l.codigo} · {granel ? kg(l.kg) : envases(d.presentacion, l.unidades)}</option>)}</select></label>}
    {emb && <Pastillas titulo="Quién recibe" nombre="modalidad" valor={modalidad} poner={setModalidad} opciones={[{ id: 'unico', nombre: 'Responsable único', apagada: !puedeUnico }, { id: 'dos', nombre: 'Entrega entre áreas', apagada: !puedeDos }]}
      ayuda={mio ? 'Usted registró este envasado. La entrega entre áreas la confirma otra persona con su sesión.' : d.entrego ? `Entrega ${d.entrego}. Recibe usted.` : 'No se sabe quién registró el envasado.'} />}
    {!granel && <>
      <Pastillas titulo="Cómo se comprobó" nombre="metodo" valor={metodo} poner={setMetodo} opciones={METODOS_RECEPCION} ayuda={METODOS_RECEPCION.find((m) => m.id === metodo)?.ayuda} />
      {metodo && <div className="alm-campos">
        <label><span className="etiqueta-campo">Envases completos <Req /></span><input inputMode="numeric" value={completos} onChange={(e) => setCompletos(e.target.value)} aria-required="true" autoComplete="off" /></label>
        <label><span className="etiqueta-campo">Peso de cada parcial (kg)</span><input inputMode="decimal" value={parciales} onChange={(e) => setParciales(e.target.value)} placeholder="Ej. 23,5 18" autoComplete="off" /><span className="ayuda-campo">Separe con un espacio. Vacío si no hay.</span></label>
        {metodo === 'muestreo' && <><label><span className="etiqueta-campo">Envases pesados <Req /></span><input inputMode="numeric" value={mn} onChange={(e) => setMn(e.target.value)} autoComplete="off" /></label>
          <label><span className="etiqueta-campo">Peso neto de la muestra (kg) <Req /></span><input inputMode="decimal" value={mk} onChange={(e) => setMk(e.target.value)} autoComplete="off" /></label></>}
        {metodo === 'individual' && <><label><span className="etiqueta-campo">Peso neto total (kg)</span><input inputMode="decimal" value={total} onChange={(e) => setTotal(e.target.value)} disabled={!!pesos.trim()} autoComplete="off" /></label>
          <label><span className="etiqueta-campo">Comprobante de balanza {!pesos.trim() && <Req />}</span><input value={comprobante} maxLength={60} onChange={(e) => setComprobante(e.target.value)} disabled={!!pesos.trim()} autoComplete="off" /></label>
          <label><span className="etiqueta-campo">O el peso de cada envase (kg)</span><textarea rows={2} value={pesos} onChange={(e) => setPesos(e.target.value)} placeholder="Ej. 50 49,8 50,1" /><span className="ayuda-campo">Incluya también los parciales.</span></label></>}
      </div>}
    </>}
    {emb && destinos.length > 0 && <Pastillas titulo="A dónde va" nombre="destino" valor={destino} poner={setDestino} opciones={[{ id: 'sector', nombre: 'Nave y sector' }, { id: 'directa', nombre: 'Carga directa' }]} />}
    {destino === 'sector' ? <CampoSector sectores={sectores} valor={sector} poner={setSector} />
      : <label><span className="etiqueta-campo">Camión o nota <Req /></span><select value={salida} onChange={(e) => setSalida(e.target.value)}><option value="">Elija</option>{destinos.map((x) => <option key={x.id} value={x.id}>{x.texto}</option>)}</select></label>}
    <div className="alm-campos">
      {destino === 'sector' && <label><span className="etiqueta-campo">Posición</span><input value={posicion} maxLength={40} onChange={(e) => setPosicion(e.target.value)} placeholder="Opcional" autoComplete="off" /></label>}
      <label><span className="etiqueta-campo">Fecha y hora de recepción <Req /></span><CampoFechaHora etiqueta="Recepción" required defaultValue={ahora} max={ahora} onChange={setHora} /></label>
    </div>
    <label><span className="etiqueta-campo">Observación {dif && <Req />}</span><textarea rows={2} maxLength={300} value={obs} onChange={(e) => setObs(e.target.value)} placeholder={dif ? 'Explique la diferencia' : 'Opcional'} /></label>
    {dialogo}
  </form>
  <Resumen filas={[['Documento', d.documento], ['Producto', d.producto], ['Declarado', granel ? kg(esp.kg) : `${envases(d.presentacion, esp.unidades)}, ${kg(esp.kg)}`], ['Recibido', cantidad], ['Destino', aDonde]]}
    aviso={dif ? `No coincide: ${dif}. Quedará como diferencia y el saldo del libro no cambia.` : c?.error ?? null} boton="Confirmar recepción" ocupado={ocupado} /></div>);
}

function Resumen({ filas, aviso, boton, ocupado }: { filas: [string, string][]; aviso: string | null; boton: string; ocupado: boolean }) {
  return (<aside className="alm-resumen" aria-label="Resumen"><h2>Antes de confirmar</h2><dl aria-live="polite">{filas.map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>
    {aviso && <p className="texto-ambar" role="status">{aviso}</p>}
    <button className="boton" type="submit" form="alm-form" disabled={ocupado}>{ocupado ? 'Guardando…' : boton}</button></aside>);
}

/** Traslado entre sectores de un lote que ya está en una nave. */
export function Transferir({ lotes, sectores, ahora, volver }: { lotes: LoteExistencia[]; sectores: SectorOpcion[]; ahora: string; volver: string }) {
  const { enviar, estado, setEstado, ocupado, dialogo } = useOperacion('transferir', volver);
  const opciones = lotes.flatMap((l) => partesLote(l).filter((p) => (p.tipo === 'sector' || p.tipo === 'nave' || p.tipo === 'sin') && p.kg > 0.05).map((p) => ({ l, p, id: `${l.lote_id}|${p.sector_id ?? ''}` })));
  const [q, setQ] = useState(''), [origen, setOrigen] = useState(''), [sector, setSector] = useState(''), [completos, setCompletos] = useState(''), [parc, setParc] = useState<string[]>([]), [kilos, setKilos] = useState('');
  const [posicion, setPosicion] = useState(''), [hora, setHora] = useState(ahora), [obs, setObs] = useState('');
  const visibles = opciones.filter((o) => o.id === origen || `${o.l.codigo} ${o.l.producto} ${o.p.lugar}`.toLowerCase().includes(q.trim().toLowerCase()));
  const o = opciones.find((x) => x.id === origen), granel = o?.l.presentacion === 'granel', suyos = o?.p.tipo === 'sector' ? o.p.parciales : [];
  const n = entero(completos), unidades = n + parc.length, kgGranel = leerKg(kilos), todo = !!o && !granel && unidades === o.p.unidades;
  const cuanto = !o ? null : granel ? kgGranel : todo ? o.p.kg : Number.isNaN(n) ? null : n * (o.l.kg_unidad ?? 0) + suyos.filter((x) => parc.includes(x.id)).reduce((t, x) => t + Number(x.kg), 0);
  const excede = !!o && (granel ? (kgGranel ?? 0) > o.p.kg : unidades > (o.p.unidades ?? 0));
  const cantidad = !o || !cuanto ? 'Por completar' : granel ? kg(cuanto) : `${envases(o.l.presentacion, unidades)}, ${kg(cuanto)}`;
  function alEnviar(e: FormEvent) {
    e.preventDefault();
    const falta = !o ? 'Elija el lote y de dónde sale.' : granel ? (!kgGranel || !(kgGranel > 0) ? 'Escriba los kilos.' : null) : Number.isNaN(n) ? 'Los envases completos van en números enteros.' : unidades === 0 ? 'Escriba cuántos envases se trasladan.' : null;
    const f2 = falta ?? (excede ? 'En ese lugar no hay tanto producto.' : !sector ? 'Elija la nave y el sector de destino.' : !hora ? 'Escriba cuándo se hizo.' : null);
    if (f2) return setEstado({ ok: false, mensaje: f2 });
    void enviar({ lote_id: o!.l.lote_id, origen_sector_id: o!.p.sector_id ?? '', sector_id: sector, completos: granel ? undefined : n, parciales: parc, kg: granel ? kgGranel : undefined, posicion, ocurrido_en: aIso(hora), observacion: obs.trim() },
      { titulo: '¿Confirmar el traslado?', texto: `Lote ${o!.l.codigo}: ${cantidad}, de ${o!.p.lugar} a ${nombreSector(sectores, sector)}. El total del lote no cambia.`, accion: 'Sí, trasladar' });
  }
  if (!opciones.length) return <p role="status">No hay producto en naves para trasladar.</p>;
  return (<div className="alm-operar"><form onSubmit={alEnviar} noValidate id="alm-form"><Fallo e={estado} />
    <div className="alm-campos">
      <label><span className="etiqueta-campo">Buscar lote o producto</span><input type="search" value={q} onChange={(e) => setQ(e.target.value)} autoComplete="off" /></label>
      <label><span className="etiqueta-campo">Lote y origen <Req /></span><select value={origen} aria-required="true" onChange={(e) => { setOrigen(e.target.value); setParc([]); setCompletos(''); setKilos(''); if (opciones.find((x) => x.id === e.target.value)?.p.sector_id === sector) setSector(''); }}>
        <option value="">{visibles.length ? 'Elija' : 'Sin resultados'}</option>{visibles.map((x) => <option key={x.id} value={x.id}>{x.l.codigo} · {x.p.lugar} · {x.p.unidades == null ? kg(x.p.kg) : detalleEnvases(x.l, x.p)}</option>)}</select></label>
    </div>
    {o && <p className="ayuda-campo">{o.l.producto}. En ese lugar: {detalleEnvases(o.l, o.p)}, {kg(o.p.kg)}.</p>}
    {o && (granel ? <label><span className="etiqueta-campo">Kilos <Req /></span><input inputMode="decimal" value={kilos} onChange={(e) => setKilos(e.target.value)} autoComplete="off" /></label> : <>
      <label><span className="etiqueta-campo">Envases completos <Req /></span><input inputMode="numeric" value={completos} onChange={(e) => setCompletos(e.target.value)} autoComplete="off" /></label>
      {suyos.length > 0 && <fieldset className="campo-grupo"><legend className="etiqueta-campo">Parciales que se trasladan</legend>{suyos.map((x) => <label key={x.id} className="alm-check"><input type="checkbox" checked={parc.includes(x.id)} onChange={(e) => setParc((v) => (e.target.checked ? [...v, x.id] : v.filter((y) => y !== x.id)))} />Parcial de {kg(x.kg)}</label>)}</fieldset>}
    </>)}
    <CampoSector sectores={sectores} valor={sector} poner={setSector} menos={o?.p.sector_id ?? undefined} />
    <div className="alm-campos"><label><span className="etiqueta-campo">Posición</span><input value={posicion} maxLength={40} onChange={(e) => setPosicion(e.target.value)} placeholder="Opcional" autoComplete="off" /></label>
      <label><span className="etiqueta-campo">Fecha y hora del traslado <Req /></span><CampoFechaHora etiqueta="Traslado" required defaultValue={ahora} max={ahora} onChange={setHora} /></label></div>
    <label><span className="etiqueta-campo">Observación</span><textarea rows={2} maxLength={300} value={obs} onChange={(e) => setObs(e.target.value)} placeholder="Opcional" /></label>
    {dialogo}</form>
    <Resumen filas={[['Lote', o?.l.codigo ?? 'Por elegir'], ['Sale de', o?.p.lugar ?? 'Por elegir'], ['Llega a', nombreSector(sectores, sector)], ['Cantidad', cantidad]]} aviso={excede ? 'En ese lugar no hay tanto producto.' : null} boton="Confirmar traslado" ocupado={ocupado} /></div>);
}

/** Una carga o consumo de un lote que estaba en varios lugares. */
export function ConfirmarOrigen({ o, lugares, volver }: { o: OrigenPendiente; lugares: { sector_id: string; lugar: string; kg: number }[]; volver: string }) {
  const { enviar, estado, setEstado, ocupado, dialogo } = useOperacion('origen', volver), [v, setV] = useState('');
  const cantidad = o.unidades == null ? kg(o.kg) : `${envases(o.presentacion, o.unidades)}, ${kg(o.kg)}`;
  return (<form noValidate onSubmit={(e) => { e.preventDefault(); if (!v) return setEstado({ ok: false, mensaje: 'Elija de dónde salió.' });
    void enviar({ movimiento_id: o.movimiento_id, ...(v === 'sin' ? { sin_ubicar: 'true' } : { sector_id: v }) }, { titulo: '¿Confirmar el origen?', texto: `Lote ${o.codigo}: ${cantidad} salieron de ${v === 'sin' ? 'lo que estaba sin ubicar' : lugares.find((x) => x.sector_id === v)?.lugar}. No cambia el saldo.`, accion: 'Sí, confirmar' }); }}>
    <Fallo e={estado} /><label>De dónde salió<select value={v} onChange={(e) => setV(e.target.value)}><option value="">Elija</option>{lugares.map((x) => <option key={x.sector_id} value={x.sector_id}>{x.lugar} ({kg(x.kg)})</option>)}<option value="sin">De lo que estaba sin ubicar</option></select></label>
    <button className="boton secundario" disabled={ocupado}>{ocupado ? 'Guardando…' : 'Confirmar origen'}</button>{dialogo}</form>);
}
