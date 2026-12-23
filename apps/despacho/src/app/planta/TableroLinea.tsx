'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  APTITUD, CONTENIDO, METODO, cantidadTexto, desvioPuntos, horaBo, kgN, pctN, type IngredienteTurno, type LineaTurno, type Metodo, type RegistroIngrediente,
} from '@/lib/lineaContinua';
import { corregirIngrediente, fijarFormula, fijarSiloDestino, fijarSiloSoya, incorporarIngrediente, marcarSinUso, type Incorporacion } from './accionesLinea';
import './linea.css';

const CLAVE_RESPONSABLE = 'linea-responsable';
type Panel = null | { tipo: 'formula' | 'origen' | 'destino' } | { tipo: 'ingrediente'; id: string } | { tipo: 'corregir'; r: RegistroIngrediente };
type Aviso = { ok: boolean; texto: string; confirmar?: Incorporacion } | null;

/**
 * Tablero del operario de una línea continua: qué fórmula corre, de qué silo sale la soya, a cuál entra la harina, los
 * ingredientes con botones de cantidad y los acumulados. Cada toque es una sola incorporación para toda la línea.
 */
export default function TableroLinea({ turnoId, v, abierto, jefes }: { turnoId: string; v: LineaTurno; abierto: boolean; jefes: { id: string; nombre: string }[] | null }) {
  const router = useRouter();
  const [panel, setPanel] = useState<Panel>(null);
  const [responsable, setResponsable] = useState('');
  const [aviso, setAviso] = useState<Aviso>(null);
  const [ocupado, setOcupado] = useState(false);
  // El envío que falló por falta de señal conserva su identificador: al repetirlo no se descuenta dos veces.
  const pendiente = useRef<{ clave: string; uid: string } | null>(null);
  useEffect(() => { try { setResponsable(sessionStorage.getItem(`${CLAVE_RESPONSABLE}-${turnoId}`) ?? ''); } catch { /* sin almacenamiento */ } }, [turnoId]);
  const guardarResponsable = (x: string) => { setResponsable(x); try { sessionStorage.setItem(`${CLAVE_RESPONSABLE}-${turnoId}`, x); } catch { /* sin almacenamiento */ } };

  async function enviar(d: Omit<Incorporacion, 'uid' | 'responsable'> & { uid?: string }, corrige?: { evento: string; motivo: string; jefe: string | null; pin: string | null }) {
    if (ocupado) return;
    if (responsable.trim().length < 3) { setAviso({ ok: false, texto: 'Escriba primero quién incorpora los ingredientes.' }); document.getElementById('ln-responsable')?.focus(); return; }
    const { uid: previo, confirmar, ...resto } = d;
    const clave = JSON.stringify([resto, corrige?.evento ?? null]);
    const uid = previo ?? (pendiente.current?.clave === clave ? pendiente.current.uid : crypto.randomUUID());
    pendiente.current = { clave, uid };
    const envio: Incorporacion = { ...resto, confirmar, uid, responsable: responsable.trim() };
    setOcupado(true);
    try {
      const r = corrige ? await corregirIngrediente(turnoId, corrige.evento, envio, corrige.motivo, corrige.jefe, corrige.pin) : await incorporarIngrediente(turnoId, envio);
      if (r.duplicado) setAviso({ ok: false, texto: r.mensaje, confirmar: { ...envio, confirmar: true } });
      else {
        pendiente.current = null;
        setAviso({ ok: r.ok, texto: r.mensaje });
        if (r.ok) { setPanel(null); router.refresh(); }
      }
    } catch {
      setAviso({ ok: false, texto: 'Sin conexión: no se sabe si se guardó. Vuelva a tocar la misma cantidad cuando tenga señal; si ya estaba, no se descuenta otra vez.' });
    } finally { setOcupado(false); }
  }

  const ing = v.ingredientes ?? [];
  const admite = v.admite === true;
  const f = v.formula;
  const elegido = panel?.tipo === 'ingrediente' ? ing.find((x) => x.producto_id === panel.id) : undefined;
  const alternar = (p: 'formula' | 'origen' | 'destino') => setPanel(panel && panel.tipo === p ? null : { tipo: p });
  const origen = (v.soya?.opciones ?? []).find((s) => s.actual);

  return (
    <section className="ln" aria-label="Línea de extrusión">
      {(v.avisos ?? []).length > 0 && <div className="ln-aviso" role="status">{v.avisos!.map((a) => <p key={a}>{a}</p>)}</div>}

      <div className="ln-estado">
        <button type="button" className="ln-caja" onClick={() => alternar('formula')} disabled={!admite} aria-expanded={panel?.tipo === 'formula'}>
          <small>Fórmula activa</small><strong>{f ? `${f.codigo} · v${f.version}` : 'Sin elegir'}</strong>
          <span>{f ? `${f.nombre} · desde las ${horaBo(f.desde)}` : 'Toque para elegirla'}</span>{admite && f && <em>Cambiar</em>}
        </button>
        <button type="button" className="ln-caja" onClick={() => alternar('origen')} disabled={!admite} aria-expanded={panel?.tipo === 'origen'}>
          <small>Soya sale de</small><strong>{origen?.codigo ?? '—'}</strong><span>{origen ? `${kgN(origen.saldo_kg, 0)} en libros` : 'Sin silo'}</span>{admite && <em>Cambiar</em>}
        </button>
        <button type="button" className="ln-caja" onClick={() => alternar('destino')} disabled={!admite} aria-expanded={panel?.tipo === 'destino'}>
          <small>Harina entra a</small><strong>{v.destino?.actual ?? '—'}</strong>
          <span>{v.destino?.residual.length ? `Ya tenía ${kgN(v.destino!.residual.reduce((s, x) => s + Number(x.kg), 0), 0)} de otro día` : 'Silo de producto'}</span>{admite && <em>Cambiar</em>}
        </button>
        <div className="ln-caja">
          <small>Extrusoras</small>
          {(v.extrusoras ?? []).map((x) => <span key={x.id}><b>{x.nombre}</b> {Number(x.marcha_h) > 0 ? `${Number(x.marcha_h).toLocaleString('es-BO', { maximumFractionDigits: 1 })} h` : 'sin horas'}</span>)}
          {admite && <Link href={`/planta/${turnoId}/registrar?tipo=parada`}>Registrar parada</Link>}
        </div>
      </div>

      {panel?.tipo === 'formula' && (
        <div className="ln-panel"><h3>{f ? 'Cambiar la fórmula' : 'Fórmula del turno'}</h3>
          {(v.formulas ?? []).length ? (
            <FormularioAccion accion={fijarFormula.bind(null, turnoId)} boton={f ? 'Cambiar fórmula' : 'Usar esta fórmula'} clase="ln-form">
              <label>Fórmula aprobada<select name="version" required defaultValue={(v.formulas ?? []).length === 1 ? v.formulas?.[0]?.version_id ?? '' : ''}>
                <option value="">Elija…</option>{(v.formulas ?? []).filter((x) => x.version_id !== f?.version_id).map((x) => <option key={x.version_id} value={x.version_id}>{x.codigo} v{x.version} · {x.nombre}</option>)}</select></label>
              {f && <label>Hora del cambio<input type="time" name="hora" required /></label>}
              {f && <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Pedido de otro producto" /></label>}
            </FormularioAccion>
          ) : <p>No hay fórmulas aprobadas para esta línea. Pídalas a Producción.</p>}
        </div>)}
      {(panel?.tipo === 'origen' || panel?.tipo === 'destino') && (
        <div className="ln-panel"><h3>{panel.tipo === 'origen' ? 'Cambiar el silo de soya' : 'Cambiar el silo de harina'}</h3>
          <FormularioAccion key={panel.tipo} accion={(panel.tipo === 'origen' ? fijarSiloSoya : fijarSiloDestino).bind(null, turnoId)} boton="Cambiar silo" clase="ln-form">
            <label>Silo nuevo<select name="silo" required defaultValue=""><option value="">Elija…</option>
              {(panel.tipo === 'origen' ? v.soya?.opciones ?? [] : v.destino?.opciones ?? []).filter((s) => !s.actual).map((s) => <option key={s.id} value={s.id}>{s.codigo} · {kgN(s.saldo_kg, 0)}{s.capacidad_kg ? ` de ${kgN(s.capacidad_kg, 0)}` : ''}</option>)}</select></label>
            <label>Hora del cambio<input type="time" name="hora" required /></label>
          </FormularioAccion>
          <p className="ln-nota">{panel.tipo === 'origen' ? 'La soya estimada del turno se reparte entre los silos por el tiempo de cada uno.' : 'Lo producido antes de esa hora queda en el silo anterior. Si el silo nuevo tiene harina de otro día, se mezclan y así queda en la trazabilidad.'}</p>
        </div>)}

      {admite && (
        <label className="ln-responsable">Quién incorpora
          <input id="ln-responsable" value={responsable} onChange={(e) => guardarResponsable(e.target.value)} maxLength={80} autoComplete="off" placeholder="Nombre del operador" /></label>)}
      {aviso && (
        <div className={aviso.ok ? 'mensaje-ok' : 'mensaje-error'} role="status">{aviso.texto}
          {aviso.confirmar && <span className="ln-confirma">
            <button type="button" className="boton" disabled={ocupado} onClick={() => enviar(aviso.confirmar!)}>Sí, es otra</button>
            <button type="button" className="boton secundario" onClick={() => { pendiente.current = null; setAviso(null); }}>No, fue la misma</button></span>}
        </div>)}

      <div className="ln-ingredientes">
        {ing.map((x) => <TarjetaIngrediente key={x.producto_id} x={x} admite={admite} ocupado={ocupado} abierto={elegido?.producto_id === x.producto_id}
          alEnviar={enviar} alAbrir={() => setPanel(elegido?.producto_id === x.producto_id ? null : { tipo: 'ingrediente', id: x.producto_id })} turnoId={turnoId} />)}
        <article className="ln-ingrediente ln-soya">
          <header><h3>{v.soya?.nombre ?? 'Soya industrial'}</h3><span className="ln-sello">Estimada</span></header>
          <p className="ln-cifra">{kgN(v.soya?.kg, 0)}</p>
          <p className="ln-nota">{pctN(v.soya?.pct)} de la mezcla{(v.soya?.origenes.length ?? 0) > 1 ? ` · ${v.soya!.origenes.map((o) => `${o.silo} ${pctN(o.parte_pct, 0)}`).join(', ')}` : ''}. Se alimenta sin pesar: sale de la producción, el rendimiento ({pctN(v.rendimiento?.rendimiento_pct)}) y lo registrado.</p>
        </article>
      </div>

      <dl className="ln-totales">
        <div><dt>Producción <i>estimada</i></dt><dd>{kgN(v.produccion_kg, 0)}</dd></div>
        <div><dt>Ingredientes registrados</dt><dd>{kgN(v.incorporado_kg)}</dd></div>
        <div><dt>Mezcla total <i>estimada</i></dt><dd>{kgN(v.mezcla_kg, 0)}</dd></div>
      </dl>
      {abierto && <p className="ln-nota">Con el turno abierto la producción se supone por las horas transcurridas menos las paradas; al cerrar se calcula con las horas anotadas de cada extrusora.</p>}

      {(v.registros ?? []).length > 0 && (
        <details className="ln-registros" open><summary>Ingredientes incorporados ({v.registros!.filter((r) => !r.anulado_en).length})</summary>
          <ul>{v.registros!.map((r) => (
            <li key={r.evento_id} className={r.anulado_en ? 'anulado' : undefined}>
              <time>{horaBo(r.hora)}</time>
              <div><strong>{r.ingrediente} · {kgN(r.kg)}</strong>
                <span>{cantidadTexto(r)} · {r.ubicacion}{r.lotes ? ` · lote ${r.lotes}` : ''} · {METODO[r.metodo]} · {r.responsable}</span>
                {r.anulado_en && <span>Anulado: {r.motivo_anulacion}</span>}{r.corrige && <span>Corrige un registro anterior</span>}</div>
              {admite && !r.anulado_en && <button type="button" className="boton secundario boton-chico" onClick={() => setPanel({ tipo: 'corregir', r })}>Corregir</button>}
              {panel?.tipo === 'corregir' && panel.r.evento_id === r.evento_id && <Corregir r={r} jefes={jefes} ocupado={ocupado} alCancelar={() => setPanel(null)} alEnviar={enviar} />}
            </li>))}</ul>
        </details>)}
    </section>
  );
}

function TarjetaIngrediente({ x, admite, ocupado, abierto, alEnviar, alAbrir, turnoId }: {
  x: IngredienteTurno; admite: boolean; ocupado: boolean; abierto: boolean; turnoId: string; alAbrir: () => void;
  alEnviar: (d: Omit<Incorporacion, 'uid' | 'responsable'>) => void;
}) {
  const desvio = desvioPuntos(x.pct, x.pct_ejecutado);
  const [lote, setLote] = useState('');
  const [hora, setHora] = useState('');
  const comun = { producto_id: x.producto_id, lote_id: lote || null, hora: hora || null };
  return (
    <article className={`ln-ingrediente${abierto ? ' abierto' : ''}`}>
      <header><h3>{x.nombre}</h3><span className="ln-nota">{x.lotes.length ? [...new Set(x.lotes.map((l) => l.silo))].join(', ') : 'Sin existencia'}</span></header>
      <p className="ln-cifra">{kgN(x.kg)}</p>
      <p className={`ln-nota${desvio != null && Math.abs(desvio) > 3 ? ' oro' : ''}`}>{x.pct != null ? `Va en ${pctN(x.pct_ejecutado)} · fórmula ${pctN(x.pct)}` : 'No está en la fórmula activa'} · quedan {kgN(x.disponible_kg, 0)}
        {Number(x.bloqueado_kg) > 0 ? ` (${kgN(x.bloqueado_kg, 0)} retenidos por Calidad)` : ''}</p>
      {x.sin_uso && <p className="ln-nota">Sin uso en el turno: {x.sin_uso}</p>}
      {admite && (<>
        <div className="ln-rapidos">
          {x.presentaciones.flatMap((p) => p.rapidas.map((n) => (
            <button key={`${p.id}-${n}`} type="button" disabled={ocupado} onClick={() => alEnviar({ ...comun, presentacion_id: p.id, unidades: String(n) })}
              aria-label={`Registrar ${n} de ${p.nombre}, ${kgN(n * Number(p.kg_unidad))}, de ${x.nombre}`}>
              <b>+{n}</b><small>{p.nombre}</small></button>)))}
          <button type="button" className="ln-otra" onClick={alAbrir} aria-expanded={abierto}>{abierto ? 'Cerrar' : x.big_bags.length ? 'Big bag u otra cantidad' : 'Otra cantidad'}</button>
        </div>
        {abierto && (
          <div className="ln-detalle">
            <div className="ln-form">
              {x.lotes.length > 1 && <label>Lote<select value={lote} onChange={(e) => setLote(e.target.value)}><option value="">El más antiguo</option>{x.lotes.map((l) => <option key={l.id} value={l.id}>{l.codigo} · {l.silo} · {kgN(l.saldo_kg, 0)}</option>)}</select></label>}
              <label>Hora real <small>(si no fue ahora)</small><input type="time" value={hora} onChange={(e) => setHora(e.target.value)} /></label>
            </div>
            {x.big_bags.length > 0 && (
              <ul className="ln-bolsas">{x.big_bags.map((b) => (
                <li key={b.id}><div><strong>{b.codigo}</strong><span>{CONTENIDO[b.contenido]} · quedan {kgN(b.saldo_kg)}</span><span className={`ln-apt ${APTITUD[b.aptitud].clase}`}>{APTITUD[b.aptitud].texto}</span></div>
                  {b.aptitud !== 'no_apto' && <CantidadLibre etiqueta="kg usados" boton="Registrar" inicial={String(b.saldo_kg).replace('.', ',')} ocupado={ocupado} alEnviar={(kg) => alEnviar({ ...comun, lote_id: null, big_bag_id: b.id, kg })} />}</li>))}</ul>)}
            {x.presentaciones.map((p) => <CantidadLibre key={p.id} etiqueta={`${p.nombre} (${kgN(p.kg_unidad)} c/u)`} boton="Registrar" ocupado={ocupado} alEnviar={(n) => alEnviar({ ...comun, presentacion_id: p.id, unidades: n })} />)}
            <CantidadLibre etiqueta="Kilogramos" boton="Registrar" conMetodo ocupado={ocupado} alEnviar={(kg, metodo) => alEnviar({ ...comun, kg, metodo })} />
            {x.registros === 0 && x.en_formula && (
              <FormularioAccion accion={marcarSinUso.bind(null, turnoId, x.producto_id)} boton="No se usó" claseBoton="boton secundario" clase="ln-form">
                <label>No se usó en este turno<input name="motivo" required minLength={3} maxLength={300} placeholder="Motivo" /></label></FormularioAccion>)}
          </div>)}
      </>)}
    </article>
  );
}

function CantidadLibre({ etiqueta, boton, inicial = '', conMetodo = false, ocupado, alEnviar }: {
  etiqueta: string; boton: string; inicial?: string; conMetodo?: boolean; ocupado: boolean; alEnviar: (v: string, metodo?: Metodo) => void;
}) {
  const [valor, setValor] = useState(inicial);
  const [metodo, setMetodo] = useState<Metodo>('pesado');
  return (
    <form className="ln-form" onSubmit={(e) => { e.preventDefault(); if (valor.trim()) alEnviar(valor, conMetodo ? metodo : undefined); }}>
      <label>{etiqueta}<input value={valor} onChange={(e) => setValor(e.target.value)} inputMode="decimal" autoComplete="off" maxLength={9} required /></label>
      {conMetodo && <label>Cómo se midió<select value={metodo} onChange={(e) => setMetodo(e.target.value as Metodo)}><option value="pesado">Pesado en balanza</option><option value="estimado">Estimado a ojo</option></select></label>}
      <button type="submit" className="boton" disabled={ocupado}>{boton}</button>
    </form>
  );
}

function Corregir({ r, jefes, ocupado, alCancelar, alEnviar }: {
  r: RegistroIngrediente; jefes: { id: string; nombre: string }[] | null; ocupado: boolean; alCancelar: () => void;
  alEnviar: (d: Omit<Incorporacion, 'uid' | 'responsable'>, c: { evento: string; motivo: string; jefe: string | null; pin: string | null }) => void;
}) {
  const porUnidad = r.presentacion === 'saco' || r.presentacion === 'balde';
  const [cantidad, setCantidad] = useState(String(porUnidad ? r.unidades : r.kg).replace('.', ','));
  const [hora, setHora] = useState(horaBo(r.hora));
  const [motivo, setMotivo] = useState('');
  const [jefe, setJefe] = useState('');
  const [pin, setPin] = useState('');
  return (
    <form className="ln-form ln-corregir" onSubmit={(e) => { e.preventDefault(); alEnviar({ producto_id: r.producto_id, ...(porUnidad ? { unidades: cantidad } : { kg: cantidad, metodo: r.metodo }), hora }, { evento: r.evento_id, motivo, jefe: jefe || null, pin: pin || null }); }}>
      <label>{porUnidad ? `Unidades correctas (${kgN(r.kg_unidad)} c/u)` : 'Kilogramos correctos'}<input value={cantidad} onChange={(e) => setCantidad(e.target.value)} inputMode="decimal" required maxLength={9} /></label>
      <label>Hora<input type="time" value={hora} onChange={(e) => setHora(e.target.value)} required /></label>
      <label>Motivo<input value={motivo} onChange={(e) => setMotivo(e.target.value)} required minLength={5} maxLength={300} placeholder="Ej. Eran dos sacos" /></label>
      {jefes && <label>Jefe que autoriza<select value={jefe} onChange={(e) => setJefe(e.target.value)} required><option value="">Elija…</option>{jefes.map((j) => <option key={j.id} value={j.id}>{j.nombre}</option>)}</select></label>}
      {jefes && <label>PIN<input type="password" inputMode="numeric" value={pin} onChange={(e) => setPin(e.target.value)} required minLength={4} maxLength={8} autoComplete="off" /></label>}
      <button type="submit" className="boton" disabled={ocupado}>Guardar corrección</button>
      <button type="button" className="boton secundario" onClick={alCancelar}>Cancelar</button>
      <p className="ln-nota">El registro anterior queda anulado y visible; la existencia vuelve a su lote y se descuenta lo correcto.</p>
    </form>
  );
}
